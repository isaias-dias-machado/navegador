defmodule NavegadorWeb.CallbackTest do
  use NavegadorWeb.ConnCase, async: true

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
end
