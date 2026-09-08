defmodule Navegador.Money do
  @moduledoc false

  @max_cents 9_223_372_036_854_775_807

  @spec parse_euros(term()) :: {:ok, non_neg_integer()} | :error
  def parse_euros(value) when is_binary(value) do
    case Regex.run(~r/\A(\d+)(?:\.(\d{1,2}))?\z/, value, capture: :all_but_first) do
      [euros, cents] -> combine_parts(euros, cents)
      [euros] -> combine_parts(euros, "")
      nil -> :error
    end
  end

  def parse_euros(value) when is_integer(value) and value >= 0 do
    cents = value * 100
    if cents <= @max_cents, do: {:ok, cents}, else: :error
  end

  def parse_euros(value) when is_float(value) and value >= 0.0 do
    cents = round(value * 100)

    if cents <= @max_cents and abs(value - cents / 100) < 1.0e-7 do
      {:ok, cents}
    else
      :error
    end
  end

  def parse_euros(_value), do: :error

  @spec format_cents(non_neg_integer()) :: String.t()
  def format_cents(cents) do
    euros = div(cents, 100)
    remainder = cents |> rem(100) |> Integer.to_string() |> String.pad_leading(2, "0")
    "#{euros}.#{remainder}"
  end

  @spec combine_parts(String.t(), String.t()) :: {:ok, non_neg_integer()} | :error
  defp combine_parts(euros, cents) do
    padded_cents = String.pad_trailing(cents, 2, "0")

    with {euros_integer, ""} <- Integer.parse(euros),
         {cents_integer, ""} <- Integer.parse(padded_cents),
         total when total <= @max_cents <- euros_integer * 100 + cents_integer do
      {:ok, total}
    else
      _failure -> :error
    end
  end
end
