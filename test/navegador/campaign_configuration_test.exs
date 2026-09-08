defmodule Navegador.CampaignConfigurationTest do
  use ExUnit.Case, async: false

  alias Navegador.CampaignConfiguration

  @configuration_keys [:campaign_target_cents, :campaign_end_date]

  setup do
    original_configuration =
      Map.new(@configuration_keys, fn key -> {key, Application.fetch_env(:navegador, key)} end)

    on_exit(fn ->
      Enum.each(original_configuration, fn {key, value} -> restore_configuration(key, value) end)
    end)
  end

  test "accepts a positive cents integer and an ISO end date" do
    Application.put_env(:navegador, :campaign_target_cents, "123456")
    Application.put_env(:navegador, :campaign_end_date, "2030-12-31")

    assert CampaignConfiguration.validate!() == :ok
    assert CampaignConfiguration.target_cents!() == 123_456
    assert CampaignConfiguration.end_date!() == ~D[2030-12-31]
  end

  test "rejects malformed or non-positive campaign targets" do
    for invalid_target <- ["", "1.00", "0", "-1", 0, nil] do
      Application.put_env(:navegador, :campaign_target_cents, invalid_target)

      assert_raise RuntimeError, "CAMPAIGN_TARGET_CENTS must be a positive integer", fn ->
        CampaignConfiguration.target_cents!()
      end
    end
  end

  test "rejects missing or malformed campaign end dates" do
    for invalid_end_date <- [nil, "", "31-12-2030", "2030-02-30"] do
      Application.put_env(:navegador, :campaign_end_date, invalid_end_date)

      assert_raise RuntimeError, fn -> CampaignConfiguration.end_date!() end
    end
  end

  @spec restore_configuration(atom(), {:ok, term()} | :error) :: :ok
  defp restore_configuration(key, {:ok, value}), do: Application.put_env(:navegador, key, value)
  defp restore_configuration(key, :error), do: Application.delete_env(:navegador, key)
end
