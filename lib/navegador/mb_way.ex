defmodule Navegador.MBWay do
  @moduledoc false

  require Logger

  alias Navegador.{Donation, Money}

  @payment_url "https://api.ifthenpay.com/spg/payment/mbway"
  @payments_list_url "https://api.ifthenpay.com/v2/payments/read"
  @payment_method "MBWAY"
  @currency "EUR"
  @result_limit 1_000

  @type completed_payment() :: %{
          required(:order_id) => pos_integer(),
          required(:amount_cents) => pos_integer(),
          required(:currency) => String.t(),
          required(:merchant_account) => String.t(),
          required(:payment_method) => String.t(),
          required(:request_id) => String.t() | nil,
          required(:paid_at) => DateTime.t() | nil
        }
  @type initialization_result() :: Navegador.initialization_result()

  @spec request_payment(Donation.t()) :: initialization_result()
  def request_payment(donation) do
    request = [
      url: @payment_url,
      json: %{
        "mbWayKey" => mbway_key(),
        "orderId" => Integer.to_string(donation.id),
        "amount" => Money.format_cents(donation.amount_cents),
        "mobileNumber" => donation.mobile_number,
        "description" => description()
      },
      retry: false,
      receive_timeout: receive_timeout()
    ]

    request
    |> request_options()
    |> Req.post()
    |> normalize_initialization_response(donation)
  rescue
    exception ->
      Logger.warning(
        "MB WAY initialization was ambiguous for order #{donation.id}: " <>
          inspect(exception.__struct__)
      )

      :unknown
  end

  @spec list_completed_payments() ::
          {:ok, [completed_payment()], boolean()} | {:error, term()}
  def list_completed_payments do
    request = [
      url: @payments_list_url,
      json: %{
        "boKey" => backoffice_key(),
        "entity" => @payment_method,
        "subEntity" => mbway_key()
      },
      retry: false,
      receive_timeout: receive_timeout()
    ]

    request
    |> request_options()
    |> Req.post()
    |> normalize_payments_response()
  rescue
    exception ->
      Logger.error("IFTHENPAY reconciliation request failed: #{inspect(exception.__struct__)}")
      {:error, :request_failed}
  end

  @spec mbway_key() :: String.t()
  def mbway_key, do: config() |> Keyword.fetch!(:mbway_key)

  @spec anti_phishing_key() :: String.t()
  def anti_phishing_key, do: config() |> Keyword.fetch!(:anti_phishing_key)

  @spec backoffice_key() :: String.t()
  def backoffice_key, do: config() |> Keyword.fetch!(:backoffice_key)

  @spec normalize_initialization_response(
          {:ok, Req.Response.t()} | {:error, Exception.t()},
          Donation.t()
        ) :: initialization_result()
  defp normalize_initialization_response({:ok, %{status: 200, body: body}}, donation)
       when is_map(body) do
    with true <- initialization_identity_matches?(body, donation),
         status when is_binary(status) <- Map.get(body, "Status") do
      initialization_status(status, optional_string(body, "RequestId"))
    else
      _invalid -> ambiguous_initialization(donation.id, :invalid_response_body)
    end
  end

  defp normalize_initialization_response({:ok, response}, donation) do
    ambiguous_initialization(donation.id, {:http_status, response.status})
  end

  defp normalize_initialization_response({:error, exception}, donation) do
    ambiguous_initialization(donation.id, exception.__struct__)
  end

  @spec initialization_identity_matches?(map(), Donation.t()) :: boolean()
  defp initialization_identity_matches?(body, donation) do
    order_matches? = normalize_order_id(Map.get(body, "orderId")) == {:ok, donation.id}
    amount_matches? = Money.parse_euros(Map.get(body, "Amount")) == {:ok, donation.amount_cents}
    order_matches? and amount_matches?
  end

  @spec initialization_status(String.t(), String.t() | nil) :: initialization_result()
  defp initialization_status("000", request_id), do: {:pending, "000", request_id}
  defp initialization_status("100", request_id), do: {:unsuccessful, "100", request_id}
  defp initialization_status("122", request_id), do: {:declined, "122", request_id}
  defp initialization_status("999", request_id), do: {:unsuccessful, "999", request_id}
  defp initialization_status(_status, _request_id), do: :unknown

  @spec ambiguous_initialization(pos_integer(), term()) :: :unknown
  defp ambiguous_initialization(order_id, reason) do
    Logger.warning(
      "MB WAY initialization was ambiguous for order #{order_id}: #{inspect(reason)}"
    )

    :unknown
  end

  @spec normalize_payments_response({:ok, Req.Response.t()} | {:error, Exception.t()}) ::
          {:ok, [completed_payment()], boolean()} | {:error, term()}
  defp normalize_payments_response(
         {:ok, %{status: 200, body: %{"status" => 200, "payments" => payments}}}
       )
       when is_list(payments) do
    normalized = Enum.flat_map(payments, &normalize_completed_payment/1)
    {:ok, normalized, length(payments) >= @result_limit}
  end

  defp normalize_payments_response({:ok, %{status: 200, body: %{"status" => status}}}) do
    Logger.error("IFTHENPAY reconciliation was rejected with status #{inspect(status)}")
    {:error, :gateway_rejected}
  end

  defp normalize_payments_response({:ok, response}) do
    Logger.error("IFTHENPAY reconciliation returned HTTP #{response.status}")
    {:error, :invalid_response}
  end

  defp normalize_payments_response({:error, exception}) do
    Logger.error("IFTHENPAY reconciliation request failed: #{inspect(exception.__struct__)}")
    {:error, :request_failed}
  end

  @spec normalize_completed_payment(term()) :: [completed_payment()]
  defp normalize_completed_payment(payment) when is_map(payment) do
    with {:ok, order_id} <- normalize_order_id(Map.get(payment, "orderId")),
         {:ok, amount_cents} <- Money.parse_euros(Map.get(payment, "amount")),
         true <- amount_cents > 0,
         entity when is_binary(entity) <- Map.get(payment, "entity"),
         merchant_account when is_binary(merchant_account) <- Map.get(payment, "subEntity") do
      [
        %{
          order_id: order_id,
          amount_cents: amount_cents,
          currency: @currency,
          merchant_account: merchant_account,
          payment_method: entity,
          request_id: optional_string(payment, "requestId"),
          paid_at: nil
        }
      ]
    else
      _invalid -> []
    end
  end

  defp normalize_completed_payment(_payment), do: []

  @spec normalize_order_id(term()) :: {:ok, pos_integer()} | :error
  defp normalize_order_id(value) when is_integer(value) and value > 0, do: {:ok, value}

  defp normalize_order_id(value) when is_binary(value) do
    case Integer.parse(value) do
      {order_id, ""} when order_id > 0 -> {:ok, order_id}
      _invalid -> :error
    end
  end

  defp normalize_order_id(_value), do: :error

  @spec optional_string(map(), String.t()) :: String.t() | nil
  defp optional_string(map, key) do
    case Map.get(map, key) do
      value when is_binary(value) and value != "" -> value
      _missing -> nil
    end
  end

  @spec request_options(keyword(), keyword()) :: keyword()
  defp request_options(request, extra_options \\ config() |> Keyword.get(:request_options, [])) do
    Keyword.merge(request, extra_options)
  end

  @spec receive_timeout() :: pos_integer()
  defp receive_timeout, do: config() |> Keyword.get(:receive_timeout, 10_000)

  @spec description() :: String.t()
  defp description, do: config() |> Keyword.get(:description, "Donativo O Navegador 20")

  @spec config() :: keyword()
  defp config, do: Application.fetch_env!(:navegador, __MODULE__)
end
