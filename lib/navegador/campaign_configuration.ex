defmodule Navegador.CampaignConfiguration do
  @moduledoc """
  Validated runtime configuration for the public campaign overview.
  """

  @default_target_cents 2_500_000

  @doc """
  Validates campaign configuration when the application starts.
  """
  @spec validate!() :: :ok
  def validate! do
    _target_cents = target_cents!()
    _end_date = end_date!()
    :ok
  end

  @doc """
  Returns the positive campaign target in cents.
  """
  @spec target_cents!() :: pos_integer()
  def target_cents! do
    :navegador
    |> Application.get_env(:campaign_target_cents, @default_target_cents)
    |> parse_target_cents!()
  end

  @doc """
  Returns the configured campaign end date.
  """
  @spec end_date!() :: Date.t()
  def end_date! do
    case Application.get_env(:navegador, :campaign_end_date) do
      %Date{} = date ->
        date

      value when is_binary(value) ->
        parse_end_date!(value)

      nil ->
        raise "CAMPAIGN_END_DATE must be set to a date in YYYY-MM-DD format"

      _invalid ->
        raise "CAMPAIGN_END_DATE must be a date in YYYY-MM-DD format"
    end
  end

  @doc """
  Returns whole UTC calendar days until the campaign ends, never less than zero.
  """
  @spec days_remaining() :: non_neg_integer()
  def days_remaining do
    end_date!()
    |> Date.diff(Date.utc_today())
    |> max(0)
  end

  @spec parse_target_cents!(term()) :: pos_integer()
  defp parse_target_cents!(value) when is_integer(value) and value > 0, do: value

  defp parse_target_cents!(value) when is_binary(value) do
    case Integer.parse(value) do
      {target_cents, ""} when target_cents > 0 -> target_cents
      _invalid -> raise "CAMPAIGN_TARGET_CENTS must be a positive integer"
    end
  end

  defp parse_target_cents!(_invalid) do
    raise "CAMPAIGN_TARGET_CENTS must be a positive integer"
  end

  @spec parse_end_date!(String.t()) :: Date.t()
  defp parse_end_date!(value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> date
      {:error, _reason} -> raise "CAMPAIGN_END_DATE must be a date in YYYY-MM-DD format"
    end
  end
end
