defmodule Navegador.PaymentProtocol do
  @moduledoc """
  Pure payment-state precedence rules.

  Callers must validate payment identity and authenticity before converting a
  callback or reconciliation record into completed-payment evidence.
  """

  @type state() :: Navegador.request_state()
  @type initialization_state() :: :pending | :unsuccessful | :declined
  @type evidence() ::
          :ambiguous
          | {:initialization, initialization_state(), String.t()}
          | {:completed, :callback}
          | {:completed, :reconciliation}
  @type decision() :: :noop | {:transition, state()}

  @doc """
  Decides a state transition from already-validated evidence.
  """
  @spec transition(state(), evidence()) :: decision()
  def transition(:unknown, {:initialization, next_state, _reason})
      when next_state in [:pending, :unsuccessful, :declined] do
    {:transition, next_state}
  end

  def transition(state, {:completed, source})
      when state in [:unknown, :pending, :unsuccessful, :declined] and
             source in [:callback, :reconciliation] do
    {:transition, :paid}
  end

  def transition(_state, _evidence), do: :noop
end
