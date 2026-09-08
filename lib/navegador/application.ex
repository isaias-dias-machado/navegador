defmodule Navegador.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  @spec start(Application.start_type(), term()) :: Supervisor.on_start()
  def start(_type, _args) do
    :ok = Navegador.CampaignConfiguration.validate!()

    children =
      [
        NavegadorWeb.Telemetry,
        Navegador.Repo,
        Navegador.RateLimiter,
        reconciliation_child(),
        {DNSCluster, query: Application.get_env(:navegador, :dns_cluster_query) || :ignore},
        {Phoenix.PubSub, name: Navegador.PubSub},
        NavegadorWeb.Endpoint
      ]
      |> Enum.reject(&is_nil/1)

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Navegador.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  @spec config_change(keyword(), keyword(), [atom()]) :: :ok
  def config_change(changed, _new, removed) do
    NavegadorWeb.Endpoint.config_change(changed, removed)
    :ok
  end

  @spec reconciliation_child() :: module() | nil
  defp reconciliation_child do
    config = Application.get_env(:navegador, Navegador.Reconciliation, [])

    if Keyword.get(config, :enabled, false) do
      Navegador.Reconciliation
    end
  end
end
