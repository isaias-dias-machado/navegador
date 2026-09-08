defmodule Navegador.PaymentIntegrationTest do
  use Navegador.DataCase, async: false

  import ExUnit.CaptureLog
  import Navegador.PaymentFixtures

  alias Ecto.Changeset
  alias Navegador.{CampaignState, Donation, MBWay, Repo}

  setup {Req.Test, :set_req_test_from_context}
  setup {Req.Test, :verify_on_exit!}

  test "intent is unknown and durable before the initialization request crosses the boundary" do
    Req.Test.expect(MBWay, fn conn ->
      assert conn.method == "POST"
      assert conn.request_path == "/spg/payment/mbway"
      assert conn.body_params["mbWayKey"] == "test-mbway-key"
      assert conn.body_params["amount"] == "12.34"
      assert conn.body_params["mobileNumber"] == "351#912345678"
      refute Map.has_key?(conn.body_params, "email")

      donation = Repo.one!(Donation)
      assert donation.state == :unknown
      assert conn.body_params["orderId"] == Integer.to_string(donation.id)

      Req.Test.json(conn, initialization_body(donation, "000", "request-1"))
    end)

    assert Navegador.create_donation(912_345_678, 1_234, {10, 0, 0, 1}) == :ok

    donation = Repo.one!(Donation)
    assert donation.state == :pending
    assert donation.request_id == "request-1"
    assert donation.status_reason == "000"
  end

  test "deterministic initialization statuses map to declined and unsuccessful" do
    assert_initialization_result("122", {:error, :declined}, {10, 0, 0, 2})
    assert_initialization_result("100", {:error, :unsuccessful}, {10, 0, 0, 3})
    assert_initialization_result("999", {:error, :unsuccessful}, {10, 0, 0, 4})
  end

  test "transport failure is ambiguous, is not retried, and leaves unknown durable state" do
    Req.Test.expect(MBWay, 1, fn conn -> Req.Test.transport_error(conn, :timeout) end)

    log =
      capture_log(fn ->
        assert Navegador.create_donation(912_345_678, 500, {10, 0, 0, 5}) == :ok
      end)

    assert log =~ "ambiguous"
    assert Repo.one!(Donation).state == :unknown
  end

  test "mismatched initialization response identity remains ambiguous" do
    Req.Test.expect(MBWay, fn conn ->
      donation = Repo.one!(Donation)

      donation
      |> initialization_body("000", "wrong-identity")
      |> Map.put("Amount", 999.99)
      |> then(&Req.Test.json(conn, &1))
    end)

    log =
      capture_log(fn ->
        assert Navegador.create_donation(912_345_678, 500, {10, 0, 0, 7}) == :ok
      end)

    assert log =~ "invalid_response_body"
    assert Repo.one!(Donation).state == :unknown
  end

  test "callback can commit paid before the initialization response without being overwritten" do
    Req.Test.expect(MBWay, fn conn ->
      donation = Repo.one!(Donation)

      assert Navegador.complete_from_callback(donation.id, donation.amount_cents, "callback-id") ==
               :committed

      Req.Test.json(conn, initialization_body(donation, "122", "initialization-id"))
    end)

    assert Navegador.create_donation(912_345_678, 700, {10, 0, 0, 6}) == :ok

    donation = Repo.one!(Donation)
    assert donation.state == :paid
    assert donation.request_id == "callback-id"
  end

  test "callback completion is exact, idempotent, and does not require RequestId" do
    donation = donation(%{amount_cents: 2_500})

    assert Navegador.complete_from_callback(donation.id, 2_501, nil) ==
             {:error, :identity_mismatch}

    assert Repo.reload!(donation).state == :unknown
    assert Navegador.complete_from_callback(donation.id, 2_500, nil) == :committed
    assert Navegador.complete_from_callback(donation.id, 2_500, "late-metadata") == :already_paid

    paid = Repo.reload!(donation)
    assert paid.state == :paid
    assert paid.request_id == "late-metadata"
  end

  test "completed evidence exceptionally overrides deterministic initialization failure" do
    donation = donation(%{state: :unsuccessful, status_reason: "100"})

    log =
      capture_log(fn ->
        assert Navegador.complete_from_callback(donation.id, donation.amount_cents, nil) ==
                 :committed
      end)

    assert log =~ "unsuccessful"
    assert Repo.reload!(donation).state == :paid
  end

  test "reconciliation validates identity, ignores duplicates, and is idempotent" do
    matching = donation(%{amount_cents: 3_000})
    mismatched = donation(%{amount_cents: 4_000})

    response = %{
      "status" => 200,
      "message" => "OK",
      "payments" => [
        completed_payment(matching),
        completed_payment(matching),
        mismatched |> completed_payment() |> Map.put("amount", 40.01),
        %{
          "orderId" => "999999",
          "amount" => 1.0,
          "entity" => "MBWAY",
          "subEntity" => "test-mbway-key"
        }
      ]
    }

    Req.Test.expect(MBWay, 2, fn conn ->
      assert conn.request_path == "/v2/payments/read"

      assert conn.body_params == %{
               "boKey" => "test-backoffice-key",
               "entity" => "MBWAY",
               "subEntity" => "test-mbway-key"
             }

      Req.Test.json(conn, response)
    end)

    assert Navegador.reconcile() == :ok
    assert Navegador.reconcile() == :ok
    assert Repo.reload!(matching).state == :paid
    assert Repo.reload!(mismatched).state == :unknown
  end

  test "total includes every paid row once and the documented external cents field" do
    donation(%{amount_cents: 1_500, state: :paid, paid_at: DateTime.utc_now()})
    donation(%{amount_cents: 2_000, state: :pending})

    CampaignState
    |> Repo.get!(1)
    |> Changeset.change(donated_external_cents: 750)
    |> Repo.update!()

    assert Navegador.get_total_amount_donated() == 2_250
  end

  @spec assert_initialization_result(
          String.t(),
          {:error, :declined | :unsuccessful},
          :inet.ip_address()
        ) :: :ok
  defp assert_initialization_result(status, expected, ip) do
    Req.Test.expect(MBWay, fn conn ->
      current = Repo.one!(from donation in Donation, order_by: [desc: donation.id], limit: 1)
      Req.Test.json(conn, initialization_body(current, status, "request-#{status}"))
    end)

    assert Navegador.create_donation(912_345_678, 1_000, ip) == expected
    :ok
  end

  @spec initialization_body(Donation.t(), String.t(), String.t()) :: map()
  defp initialization_body(donation, status, request_id) do
    %{
      "Amount" => donation.amount_cents / 100,
      "Message" => "gateway message",
      "orderId" => Integer.to_string(donation.id),
      "RequestId" => request_id,
      "Status" => status
    }
  end

  @spec completed_payment(Donation.t()) :: map()
  defp completed_payment(donation) do
    %{
      "amount" => donation.amount_cents / 100,
      "entity" => "MBWAY",
      "orderId" => Integer.to_string(donation.id),
      "requestId" => "payment-#{donation.id}",
      "subEntity" => "test-mbway-key"
    }
  end
end
