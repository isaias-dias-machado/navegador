defmodule Navegador.Reconciliation do
  @moduledoc false

  use GenServer

  require Logger

  @default_interval :timer.hours(6)

  @type state() :: %{required(:interval) => pos_integer()}

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(options) do
    GenServer.start_link(__MODULE__, options, name: __MODULE__)
  end

  @impl true
  @spec init(keyword()) :: {:ok, state(), {:continue, :reconcile}}
  def init(options) do
    config = Application.get_env(:navegador, __MODULE__, [])
    interval = Keyword.get(options, :interval, Keyword.get(config, :interval, @default_interval))
    {:ok, %{interval: interval}, {:continue, :reconcile}}
  end

  @impl true
  @spec handle_continue(:reconcile, state()) :: {:noreply, state()}
  def handle_continue(:reconcile, state) do
    run_reconciliation()
    schedule(state.interval)
    {:noreply, state}
  end

  @impl true
  @spec handle_info(:reconcile, state()) :: {:noreply, state()}
  def handle_info(:reconcile, state) do
    run_reconciliation()
    schedule(state.interval)
    {:noreply, state}
  end

  @spec run_reconciliation() :: :ok
  defp run_reconciliation do
    case Navegador.reconcile() do
      :ok -> :ok
      {:error, reason} -> Logger.error("IFTHENPAY reconciliation failed: #{inspect(reason)}")
    end

    :ok
  rescue
    exception ->
      Logger.error("IFTHENPAY reconciliation crashed: #{inspect(exception.__struct__)}")
      :ok
  end

  @spec schedule(pos_integer()) :: reference()
  defp schedule(interval), do: Process.send_after(self(), :reconcile, interval)
end
