defmodule Navegador do
  @moduledoc """
  * Req dependency used for requests.
  * Reconciliation functions are called via a reconciliation GenServer.
  * Amounts are expressed in cents in the core (transformed upon request send/receival)

  I can't guarantee atomicity between the gatway and my backend. If you check
  the ifthenpay API you can see that there is no way to reconcile pending requests.
  OrderId is the only payment identification I care about since I may not get RequestId
  in the case where the reply to the POST request may be lost. OrderIds are permanent,
  unique within the merchant account and never reused. Amount, currency, merchant account
  and payment method must also match before a payment is accepted as belonging to an order.
  RequestId is optional metadata.

  Each call to `create_donation/3` is an independent attempt with a new OrderId. Ambiguous
  requests are never automatically retried. The user is responsible for retries and each
  request they confirm in the MBWay app is a separate donation.

  The request states describe what this application knows:

  * `unknown` - the request is persisted locally but the gateway outcome is unknown.
  * `pending` - the payment initialization request was acknowledged by the gateway.
  * `unsuccessful` - the gateway reported a failure in the gateway.
    The specific reason is stored separately.
  * `declined` - the gateway declined the request.
  * `paid` - a completed payment was positively verified.

  Payment state precedence:

  * `unknown` can transition to `pending`, `unsuccessful`, `declined` or `paid`.
  * `pending` can transition to `paid`.
  * `unsuccessful` and `declined` can transition to `paid` if completed payment evidence is
  later received via callback or reconciliation, but it should never happen in
  prectice and must be logged as with warning level.
  * `paid` never transitions to another state. Arrival order must never override these rules.
  * A timeout, an unrecognized reply or absence from the completed payments list causes no
    state transition.

  The status of a pending request can only be queried with a RequestId. If the POST reply is
  lost, the request cannot be reconciled as pending, rejected or expired using its OrderId.
  It can still be reconciled as paid through a callback or the completed payments list.

  MB WAY API:
  https://ifthenpay.com/docs/en/api/mbway/

  List of payments API:
  https://www.ifthenpay.com/docs/en/api/list-of-payments-rest/
  """

  @type request_state() :: :unknown | :pending | :unsuccessful | :paid | :declined
  @type validation_result() :: {:error, :bad_phone_number} | {:error, :bad_amount}
  @type request_payload() :: map()
  @type initialization_result() ::
          :unknown
          | {:pending, String.t()}
          | {:declined, String.t()}
          | {:unsuccessful, String.t()}

  @typedoc """
  Controller matches agains this type
  """
  @type create_donation_result() ::
          :ok
          | {:error, :declined}
          | {:error, :unsuccessful}
          | {:error, :rate_limit_hit}
          | validation_result()

  @doc """
    * phone numbers are strings with 9 digits and need to be converted into 351#123456789
    * amount are euros expressed in cents.

    We need 4 user facing messages:
    * bad phone number
    * bad amount
    * {:error, :unsuccessful} -> redirect into retry page
    * {:error, :declined} -> redirect into payment denied, check your data page
    * :ok -> redirect into success page "Payments are made after confirmation in the app. Check the
    MBWay app. Feel free to retry if it hasn't arrived, you will be
    charged after confirmation in the app, only confirm once if you intend to donate once."

    `:ok` means that the caller should show the MBWay guidance page. It does not mean that
    the gateway accepted the request or that a payment was completed.
  """
  @spec create_donation(integer(), integer(), tuple()) :: create_donation_result()
  def create_donation(phone_number, amount, ip) do
    with :ok <- validate_phone_number(phone_number),
         :ok <- validate_amount(amount),
         # Use ETS storage
         :ok <- validate_rate_limit(ip) do
      phone_number = normalize_phone(phone_number)

      # attributes order_id atomically so no repeated order_ids, database failure should raise error.
      # The request is persisted as unknown before any network request is made.
      request_payload = create_and_persist_unknown_request(phone_number, amount)

      # This function normalizes MB WAY initialization responses. The meaning of a status
      # returned by the separate payment status endpoint is not used here.
      # reason is the status code of the request: "000" | "100" | "122" | "999"
      case send_to_ifthenpay(request_payload) do
        :unknown ->
          :ok

        {:pending, reason} ->
          transition_persisted_request(request_payload, :pending, reason)
          :ok

        {:declined, reason} ->
          transition_persisted_request(request_payload, :declined, reason)
          {:error, :declined}

        {:unsuccessful, reason} ->
          transition_persisted_request(request_payload, :unsuccessful, reason)
          {:error, :unsuccessful}
      end
    end
  end

  @doc """
  * Requests can be in `unknown` state which means that they could either have been
  dropped or processed.

  * Callbacks can get dropped by the network so requests in `pending` state
  might have to become `paid`.

  This function can only transition requests into `paid` state.

  Completed payments must match an existing request's merchant account, payment method,
  OrderId and amount. Unknown or mismatched records cause no financial state transition.
  Absence from the list also causes no state transition.

  Genserver calls every 6 hours. (Because ifthenpay does 8 five minute retries,
  and 5 hourly retries after the first 8: total 5h40min)

  Reconciliation also runs after startup and covers periods when the application was down;
  it does not only inspect payments since the latest timer tick. Repeated and overlapping
  completed payment results must be harmless.

  Is idempotent.
  """
  @spec reconcile() :: :ok
  def reconcile() do
    source_of_truth_list = get_ifthenpay_list_of_payments()
    reconcile_database(source_of_truth_list)
  end

  @doc """
  Returns the sum of all requests with status `paid` summed with a
  `donated_external` ammount that is updated manually
  """
  @spec get_total_amount_donated() :: non_neg_integer()
  def get_total_amount_donated() do
    not_implemented!()
  end

  @doc """
  Updates the `donated_external` database field
  """
  @spec update_donated_external() :: :ok
  def update_donated_external() do
    not_implemented!()
  end

  @spec validate_phone_number(integer()) :: :ok | {:error, :bad_phone_number}
  defp validate_phone_number(_phone_number), do: not_implemented!()

  @spec validate_amount(integer()) :: :ok | {:error, :bad_amount}
  defp validate_amount(_amount), do: not_implemented!()

  @spec validate_rate_limit(tuple()) :: :ok | {:error, :rate_limit_hit}
  defp validate_rate_limit(_ip), do: not_implemented!()

  @spec normalize_phone(integer()) :: String.t()
  defp normalize_phone(_phone_number), do: not_implemented!()

  @spec create_and_persist_unknown_request(String.t(), integer()) :: request_payload()
  defp create_and_persist_unknown_request(_phone_number, _amount), do: not_implemented!()

  @spec send_to_ifthenpay(request_payload()) :: initialization_result()
  defp send_to_ifthenpay(_request_payload), do: not_implemented!()

  @spec transition_persisted_request(
          request_payload(),
          request_state(),
          String.t()
        ) :: :ok
  defp transition_persisted_request(_request_payload, _state, _reason),
    do: not_implemented!()

  @spec get_ifthenpay_list_of_payments() :: [map()]
  defp get_ifthenpay_list_of_payments(), do: not_implemented!()

  @spec reconcile_database([map()]) :: :ok
  defp reconcile_database(_payments), do: not_implemented!()

  @spec not_implemented!() :: term()
  defp not_implemented!(), do: Application.fetch_env!(:navegador, :not_implemented)
end
