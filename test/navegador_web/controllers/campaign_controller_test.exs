defmodule NavegadorWeb.CampaignControllerTest do
  use NavegadorWeb.ConnCase, async: false

  alias Ecto.Changeset
  alias Navegador.{CampaignState, Repo}

  import Navegador.PaymentFixtures

  setup do
    original_target = Application.fetch_env(:navegador, :campaign_target_cents)
    original_end_date = Application.fetch_env(:navegador, :campaign_end_date)

    on_exit(fn ->
      restore_configuration(:campaign_target_cents, original_target)
      restore_configuration(:campaign_end_date, original_end_date)
    end)

    Application.put_env(:navegador, :campaign_target_cents, 4_000)
    Application.put_env(:navegador, :campaign_end_date, Date.add(Date.utc_today(), 18))

    :ok
  end

  test "returns every statistic displayed by the campaign overview", %{conn: conn} do
    donation(%{
      amount_cents: 1_500,
      mobile_number: "351#911111111",
      paid_at: DateTime.utc_now(),
      state: :paid
    })

    donation(%{
      amount_cents: 500,
      mobile_number: "351#911111111",
      paid_at: DateTime.utc_now(),
      state: :paid
    })

    donation(%{
      amount_cents: 1_000,
      mobile_number: "351#922222222",
      paid_at: DateTime.utc_now(),
      state: :paid
    })

    donation(%{amount_cents: 9_000, mobile_number: "351#933333333", state: :pending})

    CampaignState
    |> Repo.get!(1)
    |> Changeset.change(donated_external_cents: 250)
    |> Repo.update!()

    response = get(conn, "/api/campaign")

    assert response.status == 200
    assert get_resp_header(response, "cache-control") == ["no-store"]

    assert json_response(response, 200) == %{
             "daysRemaining" => 18,
             "donatedCents" => 3_250,
             "fundedPercentage" => 81,
             "supporters" => 2,
             "targetCents" => 4_000
           }
  end

  test "reports overfunding and clamps an elapsed campaign to zero days", %{conn: conn} do
    Application.put_env(:navegador, :campaign_target_cents, 1_000)
    Application.put_env(:navegador, :campaign_end_date, Date.add(Date.utc_today(), -1))

    donation(%{amount_cents: 1_505, paid_at: DateTime.utc_now(), state: :paid})

    response = conn |> get("/api/campaign") |> json_response(200)

    assert response["fundedPercentage"] == 151
    assert response["daysRemaining"] == 0
  end

  @spec restore_configuration(atom(), {:ok, term()} | :error) :: :ok
  defp restore_configuration(key, {:ok, value}), do: Application.put_env(:navegador, key, value)
  defp restore_configuration(key, :error), do: Application.delete_env(:navegador, key)
end
