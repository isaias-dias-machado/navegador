defmodule Navegador do
  @moduledoc """
  Core MB WAY donation protocol.

  * Req is used for requests.
  * Reconciliation is called via a reconciliation GenServer.
  * Amounts are expressed in cents in the core and converted at the HTTP boundaries.

  Atomicity cannot be guaranteed between the gateway and this backend. The IFTHENPAY API
  cannot reconcile pending requests using OrderId. OrderId is the payment identification
  this application relies on because RequestId may be lost with the POST response. OrderIds
  are permanent, unique within the merchant account, and never reused. Amount, currency,
  merchant account, and payment method must also match before accepting a payment.
  RequestId is optional metadata.

  Every `create_donation/3` call is a separate attempt with a new, durably persisted
  OrderId. Ambiguous gateway requests are not retried by this application; the user owns
  retries and confirms each intended donation in MB WAY.

  States describe local knowledge:

  * `unknown` - intent is durable but the gateway outcome is unknown.
  * `pending` - initialization was acknowledged by the gateway.
  * `unsuccessful` - initialization deterministically failed (`100` or `999`).
  * `declined` - initialization was declined (`122`).
  * `paid` - a completed payment was positively verified.

  State precedence:

  * `unknown` can transition to `pending`, `unsuccessful`, `declined`, or `paid`.
  * `pending` can transition to `paid`.
  * `unsuccessful` and `declined` can exceptionally transition to `paid` when later
    completed-payment evidence arrives; this is logged as a warning.
  * `paid` never transitions to another state. Arrival order cannot override this rule.
  * A timeout, unrecognized response, or absence from the completed-payments list causes
    no state transition.

  Pending status can only be queried with RequestId. If the POST response is lost, the
  attempt cannot be reconciled as pending, rejected, or expired using OrderId. It can still
  be reconciled as paid through a callback or the completed-payments list.

  MB WAY API:
  https://ifthenpay.com/docs/en/api/mbway/

  List of payments API:
  https://www.ifthenpay.com/docs/en/api/list-of-payments-rest/
  """

  import Ecto.Query

  require Logger

  alias Ecto.Changeset

  alias Navegador.{
    CampaignConfiguration,
    CampaignState,
    Donation,
    MBWay,
    PaymentProtocol,
    RateLimiter,
    Repo
  }

  @max_sqlite_integer 9_223_372_036_854_775_807
  @max_order_id_length 15

  @type request_state() :: :unknown | :pending | :unsuccessful | :paid | :declined
  @type validation_result() :: {:error, :bad_phone_number} | {:error, :bad_amount}
  @type initialization_result() ::
          :unknown
          | {:pending, String.t(), String.t() | nil}
          | {:declined, String.t(), String.t() | nil}
          | {:unsuccessful, String.t(), String.t() | nil}
  @type callback_result() ::
          :committed
          | :already_paid
          | {:error, :identity_mismatch | :unknown_order | term()}
  @type campaign_overview() :: %{
          donated_cents: non_neg_integer(),
          target_cents: pos_integer(),
          funded_percentage: non_neg_integer(),
          supporters: non_neg_integer(),
          days_remaining: non_neg_integer()
        }

  @typedoc "Result interpreted by the donation HTTP controller."
  @type create_donation_result() ::
          :ok
          | {:error, :declined}
          | {:error, :unsuccessful}
          | {:error, :rate_limit_hit}
          | validation_result()

  @doc """
  Persists a donation attempt before sending its MB WAY initialization request.

  Phone numbers contain exactly nine digits and are normalized to `351#123456789`.
  `:ok` tells the caller to show MB WAY guidance; it does not mean payment completed.
  `:declined` tells the caller to show the denied/check-your-data message, while
  `:unsuccessful` tells it to offer a fresh user-initiated attempt.
  """
  @spec create_donation(integer(), integer(), :inet.ip_address()) :: create_donation_result()
  def create_donation(phone_number, amount, ip) do
    with :ok <- validate_phone_number(phone_number),
         :ok <- validate_amount(amount),
         :ok <- validate_rate_limit(ip) do
      phone_number = normalize_phone(phone_number)
      donation = create_and_persist_unknown_request(phone_number, amount)

      donation
      |> send_to_ifthenpay()
      |> persist_initialization_result(donation)
      |> creation_result()
    end
  end

  @doc """
  Records an authenticated MB WAY callback using OrderId and amount as identity.

  RequestId is optional metadata. The callback controller must authenticate the
  anti-phishing key and parse the amount before calling this function.
  """
  @spec complete_from_callback(pos_integer(), pos_integer(), String.t() | nil) ::
          callback_result()
  def complete_from_callback(order_id, amount_cents, request_id) do
    payment = %{
      order_id: order_id,
      amount_cents: amount_cents,
      currency: "EUR",
      merchant_account: MBWay.mbway_key(),
      payment_method: "MBWAY",
      request_id: request_id,
      paid_at: nil
    }

    transaction_result =
      Repo.transaction(
        fn -> complete_one_payment(payment, :callback, :strict) end,
        mode: :immediate
      )

    case transaction_result do
      {:ok, result} -> result
      {:error, reason} -> {:error, reason}
    end
  rescue
    exception ->
      Logger.error("callback payment transition failed: #{inspect(exception.__struct__)}")
      {:error, :database_failure}
  end

  @doc """
  Reconciles completed MB WAY payments. Only positively listed, exactly matching records
  can become paid. The operation is idempotent and runs at startup and every six hours.
  """
  @spec reconcile() :: :ok | {:error, term()}
  def reconcile do
    with {:ok, payments, result_limit_reached?} <- get_ifthenpay_list_of_payments(),
         :ok <- reconcile_database(payments) do
      if result_limit_reached? do
        Logger.warning("IFTHENPAY reconciliation reached the 1,000-payment result limit")
        {:error, :result_limit_reached}
      else
        :ok
      end
    end
  end

  @doc """
  Returns the current values displayed in the public campaign overview.

  Supporters are distinct mobile numbers attached to paid MB WAY donations. The external
  amount contributes to donated cents but has no corresponding supporter information.
  """
  @spec get_campaign_overview() :: campaign_overview()
  def get_campaign_overview do
    {paid_cents, supporters, donated_external_cents} = campaign_database_statistics()
    donated_cents = paid_cents + donated_external_cents
    target_cents = CampaignConfiguration.target_cents!()

    %{
      donated_cents: donated_cents,
      target_cents: target_cents,
      funded_percentage: funded_percentage(donated_cents, target_cents),
      supporters: supporters,
      days_remaining: CampaignConfiguration.days_remaining()
    }
  end

  @doc """
  Returns paid MB WAY donations plus the read-only external amount in campaign state.

  The external amount is stored in cents for a future Telegram bot; this application does
  not currently expose a writer for it.
  """
  @spec get_total_amount_donated() :: non_neg_integer()
  def get_total_amount_donated do
    {paid_cents, _supporters, donated_external_cents} = campaign_database_statistics()
    paid_cents + donated_external_cents
  end

  @spec campaign_database_statistics() ::
          {non_neg_integer(), non_neg_integer(), non_neg_integer()}
  defp campaign_database_statistics do
    {:ok, statistics} =
      Repo.transaction(fn ->
        paid_donations = where(Donation, [donation], donation.state == :paid)

        paid_cents = Repo.aggregate(paid_donations, :sum, :amount_cents) || 0

        supporters =
          paid_donations
          |> select([donation], count(donation.mobile_number, :distinct))
          |> Repo.one!()

        campaign_state = Repo.get!(CampaignState, 1)
        {paid_cents, supporters, campaign_state.donated_external_cents}
      end)

    statistics
  end

  @spec funded_percentage(non_neg_integer(), pos_integer()) :: non_neg_integer()
  defp funded_percentage(donated_cents, target_cents) do
    div(donated_cents * 100 + div(target_cents, 2), target_cents)
  end

  @spec validate_phone_number(integer()) :: :ok | {:error, :bad_phone_number}
  defp validate_phone_number(phone_number)
       when phone_number >= 100_000_000 and phone_number <= 999_999_999,
       do: :ok

  defp validate_phone_number(_phone_number), do: {:error, :bad_phone_number}

  @spec validate_amount(integer()) :: :ok | {:error, :bad_amount}
  defp validate_amount(amount) when amount > 0 and amount <= @max_sqlite_integer, do: :ok
  defp validate_amount(_amount), do: {:error, :bad_amount}

  @spec validate_rate_limit(:inet.ip_address()) :: :ok | {:error, :rate_limit_hit}
  defp validate_rate_limit(ip), do: RateLimiter.check(ip)

  @spec normalize_phone(integer()) :: String.t()
  defp normalize_phone(phone_number), do: "351##{phone_number}"

  @spec create_and_persist_unknown_request(String.t(), pos_integer()) :: Donation.t()
  defp create_and_persist_unknown_request(phone_number, amount) do
    donation =
      phone_number
      |> Donation.intent_changeset(amount, MBWay.mbway_key())
      |> Repo.insert!()

    order_id = Integer.to_string(donation.id)

    if String.length(order_id) > @max_order_id_length do
      raise "generated IFTHENPAY OrderId exceeds 15 characters"
    end

    donation
  end

  @spec send_to_ifthenpay(Donation.t()) :: initialization_result()
  defp send_to_ifthenpay(donation), do: MBWay.request_payment(donation)

  @spec persist_initialization_result(initialization_result(), Donation.t()) :: request_state()
  defp persist_initialization_result(:unknown, _donation), do: :unknown

  defp persist_initialization_result({state, reason, request_id}, donation) do
    transition_persisted_request(donation, state, reason, request_id)
  end

  @spec transition_persisted_request(
          Donation.t(),
          :pending | :unsuccessful | :declined,
          String.t(),
          String.t() | nil
        ) :: request_state()
  defp transition_persisted_request(donation, next_state, reason, request_id) do
    transaction_result =
      Repo.transaction(
        fn ->
          current = Repo.get!(Donation, donation.id)
          evidence = {:initialization, next_state, reason}
          attributes = initialization_attributes(current, evidence, reason, request_id)

          current
          |> Changeset.change(attributes)
          |> Repo.update!()
          |> Map.fetch!(:state)
        end,
        mode: :immediate
      )

    case transaction_result do
      {:ok, state} -> state
      {:error, _reason} -> initialization_commit_failed(donation.id)
    end
  rescue
    _exception -> initialization_commit_failed(donation.id)
  end

  @spec initialization_attributes(
          Donation.t(),
          PaymentProtocol.evidence(),
          String.t(),
          String.t() | nil
        ) :: map()
  defp initialization_attributes(donation, evidence, reason, request_id) do
    metadata = maybe_request_id(%{status_reason: reason}, donation, request_id)

    case PaymentProtocol.transition(donation.state, evidence) do
      {:transition, state} -> Map.put(metadata, :state, state)
      :noop -> metadata
    end
  end

  @spec initialization_commit_failed(pos_integer()) :: :unknown
  defp initialization_commit_failed(order_id) do
    Logger.error("initialization transition was not persisted for order #{order_id}")
    :unknown
  end

  @spec creation_result(request_state()) :: :ok | {:error, :declined | :unsuccessful}
  defp creation_result(state) when state in [:unknown, :pending, :paid], do: :ok
  defp creation_result(:declined), do: {:error, :declined}
  defp creation_result(:unsuccessful), do: {:error, :unsuccessful}

  @spec get_ifthenpay_list_of_payments() ::
          {:ok, [MBWay.completed_payment()], boolean()} | {:error, term()}
  defp get_ifthenpay_list_of_payments, do: MBWay.list_completed_payments()

  @spec reconcile_database([MBWay.completed_payment()]) :: :ok | {:error, term()}
  defp reconcile_database(payments) do
    transaction_result =
      Repo.transaction(
        fn ->
          Enum.each(payments, &complete_one_payment(&1, :reconciliation, :ignore_invalid))
        end,
        mode: :immediate
      )

    case transaction_result do
      {:ok, :ok} -> :ok
      {:error, reason} -> {:error, reason}
    end
  rescue
    exception ->
      Logger.error("reconciliation database transaction failed: #{inspect(exception.__struct__)}")

      {:error, :database_failure}
  end

  @spec complete_one_payment(
          MBWay.completed_payment(),
          :callback | :reconciliation,
          :strict | :ignore_invalid
        ) :: :committed | :already_paid | :ignored | no_return()
  defp complete_one_payment(payment, source, invalid_mode) do
    case Repo.get(Donation, payment.order_id) do
      nil -> invalid_completion(invalid_mode, :unknown_order)
      donation -> complete_known_payment(donation, payment, source, invalid_mode)
    end
  end

  @spec complete_known_payment(
          Donation.t(),
          MBWay.completed_payment(),
          :callback | :reconciliation,
          :strict | :ignore_invalid
        ) :: :committed | :already_paid | :ignored | no_return()
  defp complete_known_payment(donation, payment, source, invalid_mode) do
    if payment_identity_matches?(donation, payment) do
      persist_completed_transition(donation, payment, source)
    else
      invalid_completion(invalid_mode, :identity_mismatch)
    end
  end

  @spec invalid_completion(:strict | :ignore_invalid, atom()) :: :ignored | no_return()
  defp invalid_completion(:ignore_invalid, _reason), do: :ignored
  defp invalid_completion(:strict, reason), do: Repo.rollback(reason)

  @spec persist_completed_transition(
          Donation.t(),
          MBWay.completed_payment(),
          :callback | :reconciliation
        ) :: :committed | :already_paid
  defp persist_completed_transition(donation, payment, source) do
    attributes = maybe_request_id(%{}, donation, payment.request_id)

    case PaymentProtocol.transition(donation.state, {:completed, source}) do
      {:transition, :paid} ->
        warn_on_exceptional_paid_transition(donation)

        donation
        |> Changeset.change(
          Map.merge(attributes, %{state: :paid, paid_at: payment.paid_at || DateTime.utc_now()})
        )
        |> Repo.update!()

        :committed

      :noop ->
        maybe_update_metadata(donation, attributes)
        :already_paid
    end
  end

  @spec maybe_request_id(map(), Donation.t(), String.t() | nil) :: map()
  defp maybe_request_id(attributes, %{request_id: nil}, request_id)
       when is_binary(request_id) and request_id != "",
       do: Map.put(attributes, :request_id, request_id)

  defp maybe_request_id(attributes, _donation, _request_id), do: attributes

  @spec maybe_update_metadata(Donation.t(), map()) :: :ok
  defp maybe_update_metadata(_donation, attributes) when map_size(attributes) == 0, do: :ok

  defp maybe_update_metadata(donation, attributes) do
    donation
    |> Changeset.change(attributes)
    |> Repo.update!()

    :ok
  end

  @spec payment_identity_matches?(Donation.t(), MBWay.completed_payment()) :: boolean()
  defp payment_identity_matches?(donation, payment) do
    donation.amount_cents == payment.amount_cents and donation.currency == payment.currency and
      donation.merchant_account == payment.merchant_account and
      donation.payment_method == payment.payment_method
  end

  @spec warn_on_exceptional_paid_transition(Donation.t()) :: :ok
  defp warn_on_exceptional_paid_transition(%{state: state, id: order_id})
       when state in [:unsuccessful, :declined] do
    Logger.warning("completed evidence moved #{state} order #{order_id} to paid")
    :ok
  end

  defp warn_on_exceptional_paid_transition(_donation), do: :ok
end
