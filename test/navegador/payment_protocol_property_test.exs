defmodule Navegador.PaymentProtocolPropertyTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Navegador.ProtocolFaultModel, as: Model

  @type response_mode() :: :arrive_then_crash | :commit | :commit_failed | :dropped
  @type callback_mode() ::
          :arrive_then_crash
          | :commit_acknowledged
          | :commit_ack_lost
          | :commit_failed_then_retry
          | :dropped
  @type noise_mode() ::
          :amount
          | :cross_order
          | :currency
          | :merchant_account
          | :none
          | :payment_method
          | :unauthenticated
          | :unknown_order
  @type order_options() :: %{
          required(:callback_before_response?) => boolean(),
          required(:callback_mode) => callback_mode(),
          required(:duplicate_callbacks) => 0..2,
          required(:gateway_paid?) => boolean(),
          required(:initialization_evidence) => Navegador.PaymentProtocol.evidence(),
          required(:intent) => :commit | :fail,
          required(:noise) => noise_mode(),
          required(:request) => :cross | :drop,
          required(:response) => response_mode()
        }
  @type reconciliation_mode() :: :arrive_then_crash | :commit | :commit_failed | :dropped
  @type scenario() :: %{
          required(:crash_after) => MapSet.t(1..10),
          required(:orders) => [order_options()],
          required(:reconciliation) => reconciliation_mode(),
          required(:selectors) => [non_neg_integer()]
        }

  property "every failure prefix preserves the financial safety invariants" do
    check all(scenario <- scenario_generator(), max_runs: 200) do
      identities = identities_for(scenario.orders)
      trace = build_trace(scenario, identities)

      identities
      |> Model.new()
      |> run_with_prefix_assertions(trace)
    end
  end

  property "callback and reconciliation converge after arbitrary loss and restart" do
    check all(scenario <- scenario_generator(), max_runs: 200) do
      identities = identities_for(scenario.orders)

      crashed_model =
        identities
        |> Model.new()
        |> Model.run(build_trace(scenario, identities))
        |> Model.apply_event(:power_loss)

      callback_recovery = Model.recover(crashed_model, :callback)
      reconciliation_recovery = Model.recover(crashed_model, :reconciliation)
      paid_at_gateway = Model.gateway_paid_ids(crashed_model)

      assert Model.safe?(callback_recovery)
      assert Model.safe?(reconciliation_recovery)
      assert paid_ids(callback_recovery) == paid_at_gateway
      assert paid_ids(reconciliation_recovery) == paid_at_gateway
      assert Model.states(callback_recovery) == Model.states(reconciliation_recovery)
      assert Model.total(callback_recovery) == Model.total(reconciliation_recovery)

      assert_same_financial_state(
        callback_recovery,
        Model.recover(callback_recovery, :callback)
      )

      assert_same_financial_state(
        reconciliation_recovery,
        Model.recover(reconciliation_recovery, :reconciliation)
      )
    end
  end

  test "each of the ten critical event boundaries is safe across power loss" do
    options = ideal_order_options()
    identities = identities_for([options])

    for stage <- 1..10 do
      scenario = %{
        orders: [options],
        crash_after: MapSet.new([stage]),
        selectors: [],
        reconciliation: :commit
      }

      model =
        identities
        |> Model.new()
        |> run_with_prefix_assertions(build_trace(scenario, identities))

      recovered = Model.recover(model, :reconciliation)

      assert Model.safe?(recovered)
      assert paid_ids(recovered) == Model.gateway_paid_ids(recovered)
    end
  end

  @spec scenario_generator() :: StreamData.t(scenario())
  defp scenario_generator do
    gen all(
          orders <- StreamData.list_of(order_options_generator(), min_length: 1, max_length: 4),
          required_crash <- StreamData.integer(1..10),
          extra_crashes <- StreamData.list_of(StreamData.integer(1..10), max_length: 4),
          selectors <- StreamData.list_of(StreamData.integer(0..100), max_length: 50),
          reconciliation <-
            StreamData.member_of([:commit, :dropped, :arrive_then_crash, :commit_failed])
        ) do
      %{
        orders: orders,
        crash_after: MapSet.new([required_crash | extra_crashes]),
        selectors: selectors,
        reconciliation: reconciliation
      }
    end
  end

  @spec order_options_generator() :: StreamData.t(order_options())
  defp order_options_generator do
    gen all(
          intent <-
            StreamData.frequency([
              {9, StreamData.constant(:commit)},
              {1, StreamData.constant(:fail)}
            ]),
          request <- StreamData.member_of([:cross, :drop]),
          initialization_evidence <- initialization_evidence_generator(),
          response <-
            StreamData.member_of([:commit, :dropped, :arrive_then_crash, :commit_failed]),
          gateway_paid? <- StreamData.boolean(),
          callback_before_response? <- StreamData.boolean(),
          callback_mode <-
            StreamData.member_of([
              :dropped,
              :arrive_then_crash,
              :commit_acknowledged,
              :commit_ack_lost,
              :commit_failed_then_retry
            ]),
          duplicate_callbacks <- StreamData.integer(0..2),
          noise <-
            StreamData.member_of([
              :none,
              :unauthenticated,
              :amount,
              :currency,
              :merchant_account,
              :payment_method,
              :unknown_order,
              :cross_order
            ])
        ) do
      %{
        intent: intent,
        request: request,
        initialization_evidence: initialization_evidence,
        response: response,
        gateway_paid?: gateway_paid?,
        callback_before_response?: callback_before_response?,
        callback_mode: callback_mode,
        duplicate_callbacks: duplicate_callbacks,
        noise: noise
      }
    end
  end

  @spec initialization_evidence_generator() :: StreamData.t(Navegador.PaymentProtocol.evidence())
  defp initialization_evidence_generator do
    StreamData.member_of([
      :ambiguous,
      {:initialization, :pending, "000"},
      {:initialization, :unsuccessful, "100"},
      {:initialization, :unsuccessful, "999"},
      {:initialization, :declined, "122"}
    ])
  end

  @spec ideal_order_options() :: order_options()
  defp ideal_order_options do
    %{
      intent: :commit,
      request: :cross,
      initialization_evidence: {:initialization, :pending, "000"},
      response: :commit,
      gateway_paid?: true,
      callback_before_response?: false,
      callback_mode: :commit_ack_lost,
      duplicate_callbacks: 1,
      noise: :amount
    }
  end

  @spec identities_for([order_options()]) :: [Model.identity()]
  defp identities_for(order_options) do
    order_options
    |> Enum.with_index(1)
    |> Enum.map(fn {_options, index} ->
      %{
        order_id: "order-#{index}",
        amount: 1_000 + index,
        currency: "EUR",
        merchant_account: "merchant-account",
        payment_method: "MBWAY"
      }
    end)
  end

  @spec build_trace(scenario(), [Model.identity()]) :: [Model.event()]
  defp build_trace(scenario, identities) do
    order_traces =
      scenario.orders
      |> Enum.zip(identities)
      |> Enum.map(fn {options, identity} ->
        identity
        |> order_trace(options, identities)
        |> insert_power_losses(scenario.crash_after)
      end)

    reconciliation_trace =
      identities
      |> reconciliation_trace(scenario.reconciliation)
      |> insert_power_losses(scenario.crash_after)

    interleave(order_traces, scenario.selectors) ++ reconciliation_trace
  end

  @spec order_trace(Model.identity(), order_options(), [Model.identity()]) :: [Model.event()]
  defp order_trace(identity, options, identities) do
    intent_event =
      case options.intent do
        :commit -> {:intent_committed, identity.order_id}
        :fail -> {:intent_commit_failed, identity.order_id}
      end

    request_event =
      case options.request do
        :cross -> {:request_crossed_boundary, identity.order_id}
        :drop -> {:request_dropped, identity.order_id}
      end

    initialization_events = initialization_events(identity, options)
    payment_events = payment_events(identity, options, identities)

    after_request =
      if options.callback_before_response? do
        payment_events ++ initialization_events
      else
        initialization_events ++ payment_events
      end

    [intent_event, request_event | after_request]
  end

  @spec initialization_events(Model.identity(), order_options()) :: [Model.event()]
  defp initialization_events(identity, options) do
    arrived =
      {:initialization_response_arrived, identity.order_id, options.initialization_evidence}

    case options.response do
      :commit ->
        [arrived, {:initialization_transition_committed, identity.order_id}]

      :dropped ->
        [{:initialization_response_dropped, identity.order_id}]

      :arrive_then_crash ->
        [arrived, :power_loss, {:initialization_transition_committed, identity.order_id}]

      :commit_failed ->
        [arrived, {:initialization_transition_failed, identity.order_id}]
    end
  end

  @spec payment_events(Model.identity(), order_options(), [Model.identity()]) :: [Model.event()]
  defp payment_events(identity, options, identities) do
    completion_events =
      if options.gateway_paid?, do: [{:payment_completed, identity.order_id}], else: []

    completion_events ++
      noise_callback_events(identity, options.noise, identities) ++
      callback_events(identity, options.callback_mode) ++
      duplicate_callback_events(identity, options.duplicate_callbacks)
  end

  @spec callback_events(Model.identity(), callback_mode()) :: [Model.event()]
  defp callback_events(identity, mode) do
    arrived = {:callback_arrived, identity.order_id, identity, true}
    committed = {:callback_transition_committed, identity.order_id}
    failed = {:callback_transition_failed, identity.order_id}
    acknowledged = {:callback_acknowledgement, identity.order_id, :received}
    acknowledgement_dropped = {:callback_acknowledgement, identity.order_id, :dropped}

    case mode do
      :dropped ->
        [{:callback_dropped, identity.order_id}]

      :arrive_then_crash ->
        [arrived, :power_loss, committed]

      :commit_acknowledged ->
        [arrived, committed, acknowledged]

      :commit_ack_lost ->
        [arrived, committed, acknowledgement_dropped, arrived, committed, acknowledged]

      :commit_failed_then_retry ->
        [arrived, failed, arrived, committed, acknowledged]
    end
  end

  @spec duplicate_callback_events(Model.identity(), 0..2) :: [Model.event()]
  defp duplicate_callback_events(identity, count) do
    Enum.flat_map(1..count//1, fn _duplicate ->
      [
        {:callback_arrived, identity.order_id, identity, true},
        {:callback_transition_committed, identity.order_id},
        {:callback_acknowledgement, identity.order_id, :received}
      ]
    end)
  end

  @spec noise_callback_events(Model.identity(), noise_mode(), [Model.identity()]) :: [
          Model.event()
        ]
  defp noise_callback_events(_identity, :none, _identities), do: []

  defp noise_callback_events(identity, :unauthenticated, _identities) do
    invalid_callback_events(identity.order_id, identity, false)
  end

  defp noise_callback_events(identity, :unknown_order, _identities) do
    unknown_identity = %{identity | order_id: "missing-#{identity.order_id}"}
    invalid_callback_events(unknown_identity.order_id, unknown_identity, true)
  end

  defp noise_callback_events(identity, mode, identities) do
    mismatched_identity = mismatch_identity(identity, mode, identities)
    invalid_callback_events(identity.order_id, mismatched_identity, true)
  end

  @spec invalid_callback_events(String.t(), Model.identity(), boolean()) :: [Model.event()]
  defp invalid_callback_events(order_id, identity, authentic?) do
    [
      {:callback_arrived, order_id, identity, authentic?},
      {:callback_transition_committed, order_id}
    ]
  end

  @spec mismatch_identity(Model.identity(), noise_mode(), [Model.identity()]) :: Model.identity()
  defp mismatch_identity(identity, :amount, _identities),
    do: %{identity | amount: identity.amount + 1}

  defp mismatch_identity(identity, :currency, _identities),
    do: %{identity | currency: "USD"}

  defp mismatch_identity(identity, :merchant_account, _identities),
    do: %{identity | merchant_account: "another-merchant"}

  defp mismatch_identity(identity, :payment_method, _identities),
    do: %{identity | payment_method: "CCARD"}

  defp mismatch_identity(identity, :cross_order, identities) do
    other_identity = Enum.find(identities, identity, &(&1.order_id != identity.order_id))
    %{identity | amount: other_identity.amount + 10_000}
  end

  @spec reconciliation_trace([Model.identity()], reconciliation_mode()) :: [Model.event()]
  defp reconciliation_trace(identities, mode) do
    mismatches = Enum.map(identities, &%{&1 | amount: &1.amount + 50_000})
    fetched = {:payments_list_fetched, identities ++ mismatches}

    case mode do
      :commit ->
        [fetched, :reconciliation_transaction_committed]

      :dropped ->
        [fetched, :reconciliation_snapshot_dropped]

      :arrive_then_crash ->
        [fetched, :power_loss, :reconciliation_transaction_committed]

      :commit_failed ->
        [fetched, :reconciliation_transaction_failed]
    end
  end

  @spec insert_power_losses([Model.event()], MapSet.t(1..10)) :: [Model.event()]
  defp insert_power_losses(events, crash_after) do
    Enum.flat_map(events, fn event ->
      if MapSet.member?(crash_after, critical_stage(event)) do
        [event, :power_loss]
      else
        [event]
      end
    end)
  end

  @spec critical_stage(Model.event()) :: 1..10 | nil
  defp critical_stage({:intent_committed, _order_id}), do: 1
  defp critical_stage({:intent_commit_failed, _order_id}), do: 1
  defp critical_stage({:request_crossed_boundary, _order_id}), do: 2
  defp critical_stage({:request_dropped, _order_id}), do: 2
  defp critical_stage({:initialization_response_arrived, _order_id, _evidence}), do: 3
  defp critical_stage({:initialization_response_dropped, _order_id}), do: 3
  defp critical_stage({:initialization_transition_committed, _order_id}), do: 4
  defp critical_stage({:initialization_transition_failed, _order_id}), do: 4
  defp critical_stage({:payment_completed, _order_id}), do: 5
  defp critical_stage({:callback_arrived, _order_id, _identity, _authentic?}), do: 6
  defp critical_stage({:callback_dropped, _order_id}), do: 6
  defp critical_stage({:callback_transition_committed, _order_id}), do: 7
  defp critical_stage({:callback_transition_failed, _order_id}), do: 7
  defp critical_stage({:callback_acknowledgement, _order_id, _result}), do: 8
  defp critical_stage({:payments_list_fetched, _identities}), do: 9
  defp critical_stage(:reconciliation_snapshot_dropped), do: 9
  defp critical_stage(:reconciliation_transaction_committed), do: 10
  defp critical_stage(:reconciliation_transaction_failed), do: 10
  defp critical_stage(:power_loss), do: nil

  @spec interleave([[Model.event()]], [non_neg_integer()]) :: [Model.event()]
  defp interleave(traces, selectors) do
    {events, remaining_traces} =
      Enum.reduce(selectors, {[], traces}, fn selector, {events, remaining_traces} ->
        active_indices = active_indices(remaining_traces)

        if active_indices == [] do
          {events, remaining_traces}
        else
          index = Enum.at(active_indices, rem(selector, length(active_indices)))
          [event | remaining] = Enum.at(remaining_traces, index)
          {[event | events], List.replace_at(remaining_traces, index, remaining)}
        end
      end)

    drain_interleaved(remaining_traces, length(selectors), events)
  end

  @spec drain_interleaved([[Model.event()]], non_neg_integer(), [Model.event()]) :: [
          Model.event()
        ]
  defp drain_interleaved(traces, cursor, events) do
    active_indices = active_indices(traces)

    if active_indices == [] do
      Enum.reverse(events)
    else
      index = Enum.at(active_indices, rem(cursor, length(active_indices)))
      [event | remaining] = Enum.at(traces, index)

      drain_interleaved(
        List.replace_at(traces, index, remaining),
        cursor + 1,
        [event | events]
      )
    end
  end

  @spec active_indices([[Model.event()]]) :: [non_neg_integer()]
  defp active_indices(traces) do
    traces
    |> Enum.with_index()
    |> Enum.reject(fn {trace, _index} -> trace == [] end)
    |> Enum.map(fn {_trace, index} -> index end)
  end

  @spec run_with_prefix_assertions(Model.t(), [Model.event()]) :: Model.t()
  defp run_with_prefix_assertions(model, trace) do
    Enum.reduce(trace, model, fn event, previous_model ->
      previous_states = Model.states(previous_model)
      next_model = Model.apply_event(previous_model, event)

      assert Model.safe?(next_model), "unsafe after #{inspect(event)}"

      Enum.each(previous_states, fn
        {order_id, :paid} -> assert Model.state(next_model, order_id) == :paid
        {_order_id, _state} -> :ok
      end)

      assert Model.total(next_model) == expected_total(next_model)
      next_model
    end)
  end

  @spec expected_total(Model.t()) :: non_neg_integer()
  defp expected_total(model) do
    model
    |> Model.ids()
    |> Enum.filter(&(Model.state(model, &1) == :paid))
    |> Enum.map(&Model.identity(model, &1).amount)
    |> Enum.sum()
  end

  @spec paid_ids(Model.t()) :: MapSet.t(String.t())
  defp paid_ids(model) do
    model
    |> Model.ids()
    |> Enum.filter(&(Model.state(model, &1) == :paid))
    |> MapSet.new()
  end

  @spec assert_same_financial_state(Model.t(), Model.t()) :: :ok
  defp assert_same_financial_state(left, right) do
    assert Model.states(left) == Model.states(right)
    assert Model.total(left) == Model.total(right)
    assert Model.safe?(right)
    :ok
  end
end
