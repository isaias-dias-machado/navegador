defmodule NavegadorWeb.Callback do
  use NavegadorWeb, :controller

  @moduledoc """
  This module should monitor callbacks from ifthenpay:

  https://ifthenpay.com/docs/en/guides/callback/

  A callback is positive evidence of a completed payment. It can mark a request as paid
  only when the anti-phishing key is valid, the OrderId belongs to an existing request and
  the amount matches. RequestId is optional metadata and is not required to identify the
  payment. Unknown or mismatched callbacks cause no financial state transition.

  A callback can race with the response to the payment initialization request. It can move
  any non-paid state to `paid`, and a later initialization response must not overwrite it.

  Is idempotent. A valid duplicate callback is a successful no-op. HTTP 200 is only
  returned after the `paid` transition is durable; a database failure must not acknowledge
  the callback so that ifthenpay can retry it.
  """

  @type paid_commit_result() :: :committed | :already_paid | {:error, term()}

  @doc """
  Acknowledges a callback according to the result of its durable paid transition.
  """
  @spec acknowledge(Plug.Conn.t(), paid_commit_result()) :: Plug.Conn.t()
  def acknowledge(conn, result) when result in [:committed, :already_paid] do
    send_resp(conn, :ok, "")
  end

  def acknowledge(conn, {:error, _reason}) do
    send_resp(conn, :internal_server_error, "")
  end
end
