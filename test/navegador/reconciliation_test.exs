defmodule Navegador.ReconciliationTest do
  use Navegador.DataCase, async: false

  alias Navegador.{MBWay, Reconciliation}

  setup {Req.Test, :set_req_test_from_context}
  setup {Req.Test, :verify_on_exit!}

  test "runs reconciliation immediately when the worker starts" do
    test_process = self()

    Req.Test.expect(MBWay, fn conn ->
      send(test_process, :reconciliation_requested)
      Req.Test.json(conn, %{"message" => "OK", "payments" => [], "status" => 200})
    end)

    start_supervised!({Reconciliation, interval: :timer.hours(6)})

    assert_receive :reconciliation_requested
  end
end
