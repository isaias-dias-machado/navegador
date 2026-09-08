defmodule NavegadorWeb.DonationControllerTest do
  use NavegadorWeb.ConnCase, async: false

  alias Navegador.{Donation, MBWay, Repo}

  setup {Req.Test, :set_req_test_from_context}
  setup {Req.Test, :verify_on_exit!}

  test "creates an attempt and returns no public OrderId", %{conn: conn} do
    Req.Test.expect(MBWay, &pending_response/1)

    conn =
      conn
      |> with_ip({198, 51, 100, 1})
      |> post_json(%{"amount" => "10.00", "mobileNumber" => "351#912345678"})

    assert conn.status == 202
    assert json_response(conn, 202) == %{"status" => "pending"}
    refute Map.has_key?(json_response(conn, 202), "orderId")
  end

  test "maps deterministic decline to an immediate error", %{conn: conn} do
    Req.Test.expect(MBWay, fn request -> initialization_response(request, "122") end)

    conn =
      conn
      |> with_ip({198, 51, 100, 2})
      |> post_json(%{"amount" => "10.00", "mobileNumber" => "351#912345678"})

    assert conn.status == 422
    assert json_response(conn, 422) == %{"error" => "declined"}
  end

  test "rejects malformed input before an intent or gateway request", %{conn: conn} do
    conn =
      conn
      |> with_ip({198, 51, 100, 3})
      |> post_json(%{"amount" => "1.001", "mobileNumber" => "not-a-phone"})

    assert conn.status == 422
    assert json_response(conn, 422) == %{"error" => "bad_phone_number"}
    assert Repo.aggregate(Donation, :count) == 0
  end

  test "limits valid gateway attempts to five per IP", %{conn: conn} do
    Req.Test.expect(MBWay, 5, &pending_response/1)
    ip = {198, 51, 100, 4}

    for _attempt <- 1..5 do
      response =
        conn
        |> recycle()
        |> with_ip(ip)
        |> post_json(%{"amount" => "1.00", "mobileNumber" => "351#912345678"})

      assert response.status == 202
    end

    limited =
      conn
      |> recycle()
      |> with_ip(ip)
      |> post_json(%{"amount" => "1.00", "mobileNumber" => "351#912345678"})

    assert limited.status == 429
    assert json_response(limited, 429) == %{"error" => "rate_limit_hit"}
  end

  @spec post_json(Plug.Conn.t(), map()) :: Plug.Conn.t()
  defp post_json(conn, params) do
    conn
    |> put_req_header("accept", "application/json")
    |> put_req_header("content-type", "application/json")
    |> post("/api/donations", Jason.encode!(params))
  end

  @spec with_ip(Plug.Conn.t(), :inet.ip_address()) :: Plug.Conn.t()
  defp with_ip(conn, ip), do: %{conn | remote_ip: ip}

  @spec pending_response(Plug.Conn.t()) :: Plug.Conn.t()
  defp pending_response(conn), do: initialization_response(conn, "000")

  @spec initialization_response(Plug.Conn.t(), String.t()) :: Plug.Conn.t()
  defp initialization_response(conn, status) do
    order_id = conn.body_params["orderId"]

    Req.Test.json(conn, %{
      "Amount" => conn.body_params["amount"],
      "Message" => "gateway message",
      "orderId" => order_id,
      "RequestId" => "request-#{order_id}",
      "Status" => status
    })
  end
end
