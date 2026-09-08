defmodule Navegador.RateLimiterTest do
  use ExUnit.Case, async: false

  alias Navegador.RateLimiter

  test "allows five attempts per IP in the configured ten-minute window" do
    ip = {192, 0, 2, 42}

    for _attempt <- 1..5 do
      assert RateLimiter.check(ip) == :ok
    end

    assert RateLimiter.check(ip) == {:error, :rate_limit_hit}
    assert RateLimiter.check({192, 0, 2, 43}) == :ok
  end
end
