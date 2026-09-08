defmodule NavegadorWeb.Callback do
  use NavegadorWeb, :controller

  @moduledoc """
  Handles authenticated IFTHENPAY callbacks:

  https://ifthenpay.com/docs/en/guides/callback/

  A callback is completed-payment evidence only after the anti-phishing key, OrderId, and
  amount are valid. RequestId is optional metadata. HTTP 200 is returned only after `paid`
  is durable or was already durable, allowing IFTHENPAY to retry database failures.
  """

  alias Navegador.{MBWay, Money}

  @type paid_commit_result() ::
          :committed
          | :already_paid
          | {:error, :identity_mismatch | :unknown_order | term()}

  @spec callback(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def callback(conn, params) do
    with :ok <- authenticate(Map.get(params, "key")),
         {:ok, order_id} <- parse_order_id(Map.get(params, "orderId")),
         {:ok, amount_cents} <- parse_amount(Map.get(params, "amount")) do
      request_id = optional_request_id(Map.get(params, "requestId"))
      acknowledge(conn, Navegador.complete_from_callback(order_id, amount_cents, request_id))
    else
      {:error, :bad_key} -> send_resp(conn, :forbidden, "")
      {:error, :bad_parameters} -> send_resp(conn, :bad_request, "")
    end
  end

  @doc "Acknowledges a callback according to its durable paid-transition result."
  @spec acknowledge(Plug.Conn.t(), paid_commit_result()) :: Plug.Conn.t()
  def acknowledge(conn, result) when result in [:committed, :already_paid] do
    send_resp(conn, :ok, "")
  end

  def acknowledge(conn, {:error, reason}) when reason in [:identity_mismatch, :unknown_order] do
    send_resp(conn, :bad_request, "")
  end

  def acknowledge(conn, {:error, _reason}) do
    send_resp(conn, :internal_server_error, "")
  end

  @spec authenticate(term()) :: :ok | {:error, :bad_key}
  defp authenticate(key) when is_binary(key) do
    expected = MBWay.anti_phishing_key()

    if byte_size(key) == byte_size(expected) and Plug.Crypto.secure_compare(key, expected) do
      :ok
    else
      {:error, :bad_key}
    end
  end

  defp authenticate(_key), do: {:error, :bad_key}

  @spec parse_order_id(term()) :: {:ok, pos_integer()} | {:error, :bad_parameters}
  defp parse_order_id(order_id) when is_binary(order_id) do
    case Integer.parse(order_id) do
      {parsed, ""} when parsed > 0 -> {:ok, parsed}
      _invalid -> {:error, :bad_parameters}
    end
  end

  defp parse_order_id(_order_id), do: {:error, :bad_parameters}

  @spec parse_amount(term()) :: {:ok, pos_integer()} | {:error, :bad_parameters}
  defp parse_amount(amount) do
    case Money.parse_euros(amount) do
      {:ok, amount_cents} when amount_cents > 0 -> {:ok, amount_cents}
      _invalid -> {:error, :bad_parameters}
    end
  end

  @spec optional_request_id(term()) :: String.t() | nil
  defp optional_request_id(request_id) when is_binary(request_id) and request_id != "",
    do: request_id

  defp optional_request_id(_request_id), do: nil
end
