defmodule Navegador.MoneyTest do
  use ExUnit.Case, async: true

  alias Navegador.Money

  test "parses and formats cents without floating-point money in the core" do
    assert Money.parse_euros("0.01") == {:ok, 1}
    assert Money.parse_euros("12.30") == {:ok, 1_230}
    assert Money.parse_euros(12.3) == {:ok, 1_230}
    assert Money.format_cents(1_230) == "12.30"
  end

  test "rejects malformed or over-precise amounts" do
    assert Money.parse_euros("1.001") == :error
    assert Money.parse_euros("-1.00") == :error
    assert Money.parse_euros("money") == :error
  end
end
