defmodule Navegador.RateLimiter do
  @moduledoc false

  use GenServer

  @table __MODULE__
  @default_limit 5
  @default_window_ms :timer.minutes(10)

  @type state() :: %{
          required(:limit) => pos_integer(),
          required(:table) => :ets.table(),
          required(:window_ms) => pos_integer()
        }

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(options) do
    GenServer.start_link(__MODULE__, options, name: __MODULE__)
  end

  @spec check(:inet.ip_address()) :: :ok | {:error, :rate_limit_hit}
  def check(ip), do: GenServer.call(__MODULE__, {:check, ip, monotonic_milliseconds()})

  @impl true
  @spec init(keyword()) :: {:ok, state()}
  def init(options) do
    config = Application.get_env(:navegador, __MODULE__, [])
    limit = Keyword.get(options, :limit, Keyword.get(config, :limit, @default_limit))

    window_ms =
      Keyword.get(options, :window_ms, Keyword.get(config, :window_ms, @default_window_ms))

    table = :ets.new(@table, [:named_table, :protected, :set])

    {:ok, %{limit: limit, table: table, window_ms: window_ms}}
  end

  @impl true
  @spec handle_call(
          {:check, :inet.ip_address(), integer()},
          GenServer.from(),
          state()
        ) :: {:reply, :ok | {:error, :rate_limit_hit}, state()}
  def handle_call({:check, ip, now}, _from, state) do
    recent = recent_attempts(state.table, ip, now - state.window_ms)

    if length(recent) < state.limit do
      true = :ets.insert(state.table, {ip, [now | recent]})
      {:reply, :ok, state}
    else
      {:reply, {:error, :rate_limit_hit}, state}
    end
  end

  @spec recent_attempts(:ets.table(), :inet.ip_address(), integer()) :: [integer()]
  defp recent_attempts(table, ip, cutoff) do
    case :ets.lookup(table, ip) do
      [{^ip, attempts}] -> Enum.filter(attempts, &(&1 > cutoff))
      [] -> []
    end
  end

  @spec monotonic_milliseconds() :: integer()
  defp monotonic_milliseconds, do: System.monotonic_time(:millisecond)
end
