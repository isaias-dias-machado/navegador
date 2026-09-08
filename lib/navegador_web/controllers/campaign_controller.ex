defmodule NavegadorWeb.CampaignController do
  use NavegadorWeb, :controller

  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, _params) do
    overview = Navegador.get_campaign_overview()

    conn
    |> put_resp_header("cache-control", "no-store")
    |> json(%{
      donatedCents: overview.donated_cents,
      targetCents: overview.target_cents,
      fundedPercentage: overview.funded_percentage,
      supporters: overview.supporters,
      daysRemaining: overview.days_remaining
    })
  end
end
