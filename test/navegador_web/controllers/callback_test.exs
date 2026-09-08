defmodule NavegadorWeb.CallbackTest do
  use NavegadorWeb.ConnCase, async: false

  import Navegador.PaymentFixtures

  alias Navegador.{Donation, Repo}
  alias NavegadorWeb.Callback

  test "acknowledges a durable paid transition", %{conn: conn} do
    conn = Callback.acknowledge(conn, :committed)

    assert conn.status == 200
    assert conn.resp_body == ""
  end

  test "does not acknowledge a failed paid transition", %{conn: conn} do
    conn = Callback.acknowledge(conn, {:error, :database_unavailable})

    assert conn.status == 500
    assert conn.resp_body == ""
  end

  test "acknowledges a duplicate after the first acknowledgement was lost", %{conn: conn} do
    first_attempt = Callback.acknowledge(conn, :committed)
    retry = Callback.acknowledge(Phoenix.ConnTest.build_conn(), :already_paid)

    assert first_attempt.status == 200
    assert retry.status == 200
  end

  test "authenticated exact callback commits paid and accepts a duplicate", %{conn: conn} do
    donation = donation(%{amount_cents: 1_234})
    params = callback_params(donation, %{"requestId" => "callback-request"})

    first = get(conn, "/api/payments/ifthenpay", params)
    duplicate = get(Phoenix.ConnTest.build_conn(), "/api/payments/ifthenpay", params)

    assert first.status == 200
    assert duplicate.status == 200

    paid = Repo.reload!(donation)
    assert paid.state == :paid
    assert paid.request_id == "callback-request"
  end

  test "RequestId is optional callback metadata", %{conn: conn} do
    donation = donation(%{amount_cents: 500})
    response = get(conn, "/api/payments/ifthenpay", callback_params(donation))

    assert response.status == 200
    assert Repo.reload!(donation).state == :paid
  end

  test "rejects bad authentication and identity without a transition", %{conn: conn} do
    donation = donation(%{amount_cents: 500})

    forbidden =
      get(conn, "/api/payments/ifthenpay", callback_params(donation, %{"key" => "wrong"}))

    mismatch =
      get(
        Phoenix.ConnTest.build_conn(),
        "/api/payments/ifthenpay",
        callback_params(donation, %{"amount" => "5.01"})
      )

    assert forbidden.status == 403
    assert mismatch.status == 400
    assert Repo.reload!(donation).state == :unknown
  end

  @spec callback_params(Donation.t(), map()) :: map()
  defp callback_params(donation, overrides \\ %{}) do
    Map.merge(
      %{
        "amount" => Navegador.Money.format_cents(donation.amount_cents),
        "key" => "test-anti-phishing-key",
        "orderId" => Integer.to_string(donation.id)
      },
      overrides
    )
  end
end
