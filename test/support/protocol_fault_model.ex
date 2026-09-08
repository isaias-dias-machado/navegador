defmodule Navegador.ProtocolFaultModel do
  @moduledoc false

  alias Navegador.PaymentProtocol
  alias Navegador.ProtocolFaultOrder, as: Order

  @type order_id() :: String.t()
  @type identity() :: Order.identity()
  @type event() ::
          :power_loss
          | :reconciliation_transaction_committed
          | :reconciliation_transaction_failed
          | :reconciliation_snapshot_dropped
          | {:callback_acknowledgement, order_id(), :received | :dropped}
          | {:callback_arrived, order_id(), identity(), boolean()}
          | {:callback_dropped, order_id()}
          | {:callback_transition_committed, order_id()}
          | {:callback_transition_failed, order_id()}
          | {:initialization_response_arrived, order_id(), PaymentProtocol.evidence()}
          | {:initialization_response_dropped, order_id()}
          | {:initialization_transition_committed, order_id()}
          | {:initialization_transition_failed, order_id()}
          | {:intent_commit_failed, order_id()}
          | {:intent_committed, order_id()}
          | {:payment_completed, order_id()}
          | {:payments_list_fetched, [identity()]}
          | {:request_crossed_boundary, order_id()}
          | {:request_dropped, order_id()}
  @type t() :: %__MODULE__{
          orders: %{required(order_id()) => Order.t()},
          reconciliation_snapshot: [identity()] | nil
        }

  @enforce_keys [:orders]
  defstruct orders: %{}, reconciliation_snapshot: nil

  @spec new([identity()]) :: t()
  def new(identities) do
    orders = Map.new(identities, &{&1.order_id, %Order{identity: &1}})
    %__MODULE__{orders: orders}
  end

  @spec run(t(), [event()]) :: t()
  def run(model, events), do: Enum.reduce(events, model, &apply_event(&2, &1))

  @spec apply_event(t(), event()) :: t()
  def apply_event(model, {:intent_committed, order_id}) do
    update_order(model, order_id, fn
      %Order{local_state: nil} = order ->
        %{
          order
          | local_state: :unknown,
            expected_state: :unknown,
            send_ready?: true
        }

      order ->
        order
    end)
  end

  def apply_event(model, {:intent_commit_failed, _order_id}), do: model

  def apply_event(model, {:request_crossed_boundary, order_id}) do
    update_order(model, order_id, fn
      %Order{local_state: state, send_ready?: true} = order when not is_nil(state) ->
        %{
          order
          | send_ready?: false,
            request_in_flight?: true,
            request_received?: true
        }

      order ->
        order
    end)
  end

  def apply_event(model, {:request_dropped, order_id}) do
    update_order(model, order_id, fn order ->
      %{order | send_ready?: false, request_in_flight?: false}
    end)
  end

  def apply_event(model, {:initialization_response_arrived, order_id, evidence}) do
    update_order(model, order_id, fn
      %Order{request_in_flight?: true} = order ->
        %{
          order
          | request_in_flight?: false,
            initialization_response: evidence
        }

      order ->
        order
    end)
  end

  def apply_event(model, {:initialization_response_dropped, order_id}) do
    update_order(model, order_id, fn order ->
      %{order | request_in_flight?: false, initialization_response: nil}
    end)
  end

  def apply_event(model, {:initialization_transition_committed, order_id}) do
    update_order(model, order_id, fn
      %Order{initialization_response: nil} = order ->
        order

      %Order{initialization_response: evidence} = order ->
        order
        |> apply_transition(evidence)
        |> Map.replace!(:initialization_response, nil)
    end)
  end

  def apply_event(model, {:initialization_transition_failed, order_id}) do
    update_order(model, order_id, &Map.replace!(&1, :initialization_response, nil))
  end

  def apply_event(model, {:payment_completed, order_id}) do
    update_order(model, order_id, fn
      %Order{request_received?: true} = order -> %{order | gateway_paid?: true}
      order -> order
    end)
  end

  def apply_event(model, {:callback_arrived, order_id, identity, authentic?}) do
    update_order(model, order_id, fn order ->
      %{order | callback_evidence: {identity, authentic?}}
    end)
  end

  def apply_event(model, {:callback_dropped, _order_id}), do: model

  def apply_event(model, {:callback_transition_committed, order_id}) do
    update_order(model, order_id, fn
      %Order{callback_evidence: {identity, authentic?}} = order ->
        if valid_completed_evidence?(order, identity, authentic?) do
          order
          |> apply_transition({:completed, :callback})
          |> Map.replace!(:callback_evidence, nil)
          |> Map.replace!(:pending_acknowledgement?, true)
        else
          %{order | callback_evidence: nil, pending_acknowledgement?: false}
        end

      order ->
        order
    end)
  end

  def apply_event(model, {:callback_transition_failed, order_id}) do
    update_order(model, order_id, fn order ->
      %{order | callback_evidence: nil, pending_acknowledgement?: false}
    end)
  end

  def apply_event(model, {:callback_acknowledgement, order_id, result}) do
    update_order(model, order_id, fn
      %Order{pending_acknowledgement?: true} = order when result == :received ->
        %{
          order
          | pending_acknowledgement?: false,
            callback_acknowledged?: true
        }

      %Order{pending_acknowledgement?: true} = order when result == :dropped ->
        %{order | pending_acknowledgement?: false}

      order ->
        order
    end)
  end

  def apply_event(model, {:payments_list_fetched, identities}) do
    %{model | reconciliation_snapshot: identities}
  end

  def apply_event(model, :reconciliation_snapshot_dropped) do
    %{model | reconciliation_snapshot: nil}
  end

  def apply_event(
        %__MODULE__{reconciliation_snapshot: nil} = model,
        :reconciliation_transaction_committed
      ),
      do: model

  def apply_event(model, :reconciliation_transaction_committed) do
    orders =
      Enum.reduce(model.reconciliation_snapshot, model.orders, &reconcile_identity/2)

    %{model | orders: orders, reconciliation_snapshot: nil}
  end

  def apply_event(model, :reconciliation_transaction_failed) do
    %{model | reconciliation_snapshot: nil}
  end

  def apply_event(model, :power_loss) do
    orders =
      Map.new(model.orders, fn {order_id, order} ->
        durable_order = %{
          order
          | send_ready?: false,
            request_in_flight?: false,
            initialization_response: nil,
            callback_evidence: nil,
            pending_acknowledgement?: false
        }

        {order_id, durable_order}
      end)

    %{model | orders: orders, reconciliation_snapshot: nil}
  end

  @spec recover(t(), :callback | :reconciliation) :: t()
  def recover(model, :callback) do
    crashed_model = apply_event(model, :power_loss)

    Enum.reduce(gateway_paid_identities(crashed_model), crashed_model, fn identity,
                                                                          recovered_model ->
      recovered_model
      |> apply_event({:callback_arrived, identity.order_id, identity, true})
      |> apply_event({:callback_transition_committed, identity.order_id})
      |> apply_event({:callback_acknowledgement, identity.order_id, :received})
    end)
  end

  def recover(model, :reconciliation) do
    crashed_model = apply_event(model, :power_loss)
    identities = gateway_paid_identities(crashed_model)

    crashed_model
    |> apply_event({:payments_list_fetched, identities})
    |> apply_event(:reconciliation_transaction_committed)
  end

  @spec ids(t()) :: [order_id()]
  def ids(model), do: Map.keys(model.orders)

  @spec identity(t(), order_id()) :: identity()
  def identity(model, order_id), do: model.orders |> Map.fetch!(order_id) |> Map.fetch!(:identity)

  @spec states(t()) :: %{required(order_id()) => Navegador.request_state() | nil}
  def states(model),
    do: Map.new(model.orders, fn {order_id, order} -> {order_id, order.local_state} end)

  @spec state(t(), order_id()) :: Navegador.request_state() | nil
  def state(model, order_id), do: model.orders |> Map.fetch!(order_id) |> Map.fetch!(:local_state)

  @spec gateway_paid_ids(t()) :: MapSet.t(order_id())
  def gateway_paid_ids(model) do
    model.orders
    |> Enum.filter(fn {_order_id, order} -> order.gateway_paid? end)
    |> Enum.map(fn {order_id, _order} -> order_id end)
    |> MapSet.new()
  end

  @spec gateway_paid_identities(t()) :: [identity()]
  def gateway_paid_identities(model) do
    model.orders
    |> Map.values()
    |> Enum.filter(& &1.gateway_paid?)
    |> Enum.map(& &1.identity)
  end

  @spec total(t()) :: non_neg_integer()
  def total(model) do
    model.orders
    |> Map.values()
    |> Enum.filter(&(&1.local_state == :paid))
    |> Enum.map(& &1.identity.amount)
    |> Enum.sum()
  end

  @spec safe?(t()) :: boolean()
  def safe?(model) do
    Enum.all?(model.orders, fn {_order_id, order} ->
      intent_precedes_request? = not order.request_received? or not is_nil(order.local_state)
      paid_has_evidence? = order.local_state != :paid or order.gateway_paid?
      acknowledgement_is_durable? = not order.callback_acknowledged? or order.local_state == :paid
      paid_once? = order.paid_transition_count <= 1
      matches_oracle? = order.local_state == order.expected_state

      intent_precedes_request? and paid_has_evidence? and acknowledgement_is_durable? and
        paid_once? and matches_oracle?
    end)
  end

  @spec apply_transition(Order.t(), PaymentProtocol.evidence()) :: Order.t()
  defp apply_transition(%Order{local_state: nil} = order, _evidence), do: order

  defp apply_transition(order, evidence) do
    expected_state = oracle_transition(order.expected_state, evidence)

    case PaymentProtocol.transition(order.local_state, evidence) do
      {:transition, :paid} ->
        %{
          order
          | local_state: :paid,
            expected_state: expected_state,
            paid_transition_count: order.paid_transition_count + 1
        }

      {:transition, state} ->
        %{order | local_state: state, expected_state: expected_state}

      :noop ->
        %{order | expected_state: expected_state}
    end
  end

  @spec oracle_transition(
          Navegador.request_state() | nil,
          PaymentProtocol.evidence()
        ) :: Navegador.request_state() | nil
  defp oracle_transition(:unknown, {:initialization, state, _reason})
       when state in [:pending, :unsuccessful, :declined],
       do: state

  defp oracle_transition(state, {:completed, source})
       when state in [:unknown, :pending, :unsuccessful, :declined] and
              source in [:callback, :reconciliation],
       do: :paid

  defp oracle_transition(state, _evidence), do: state

  @spec valid_completed_evidence?(Order.t(), identity(), boolean()) :: boolean()
  defp valid_completed_evidence?(order, identity, authentic?) do
    authentic? and order.gateway_paid? and order.identity == identity
  end

  @spec reconcile_identity(identity(), %{required(order_id()) => Order.t()}) :: %{
          required(order_id()) => Order.t()
        }
  defp reconcile_identity(identity, orders) do
    case Map.fetch(orders, identity.order_id) do
      {:ok, order} ->
        updated_order = reconcile_order(order, identity)
        Map.put(orders, identity.order_id, updated_order)

      :error ->
        orders
    end
  end

  @spec reconcile_order(Order.t(), identity()) :: Order.t()
  defp reconcile_order(order, identity) do
    if valid_completed_evidence?(order, identity, true) do
      apply_transition(order, {:completed, :reconciliation})
    else
      order
    end
  end

  @spec update_order(t(), order_id(), (Order.t() -> Order.t())) :: t()
  defp update_order(model, order_id, update) do
    case Map.fetch(model.orders, order_id) do
      {:ok, order} -> %{model | orders: Map.put(model.orders, order_id, update.(order))}
      :error -> model
    end
  end
end
