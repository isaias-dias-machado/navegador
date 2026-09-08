defmodule NavegadorWeb.DonationController do
  use NavegadorWeb, :controller

  alias Navegador.Money

  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, params) do
    with {:ok, phone_number} <- parse_phone(Map.get(params, "mobileNumber")),
         {:ok, amount_cents} <- parse_amount(Map.get(params, "amount")) do
      conn
      |> donation_response(Navegador.create_donation(phone_number, amount_cents, conn.remote_ip))
    else
      {:error, reason} -> donation_response(conn, {:error, reason})
    end
  end

  @spec donation_response(Plug.Conn.t(), Navegador.create_donation_result()) :: Plug.Conn.t()
  defp donation_response(conn, :ok) do
    conn
    |> put_status(:accepted)
    |> json(%{status: "pending"})
  end

  defp donation_response(conn, {:error, :declined}) do
    error_response(conn, :unprocessable_entity, "declined")
  end

  defp donation_response(conn, {:error, :unsuccessful}) do
    error_response(conn, :service_unavailable, "unsuccessful")
  end

  defp donation_response(conn, {:error, :rate_limit_hit}) do
    error_response(conn, :too_many_requests, "rate_limit_hit")
  end

  defp donation_response(conn, {:error, :bad_phone_number}) do
    error_response(conn, :unprocessable_entity, "bad_phone_number")
  end

  defp donation_response(conn, {:error, :bad_amount}) do
    error_response(conn, :unprocessable_entity, "bad_amount")
  end

  @spec error_response(Plug.Conn.t(), Plug.Conn.status(), String.t()) :: Plug.Conn.t()
  defp error_response(conn, status, error) do
    conn
    |> put_status(status)
    |> json(%{error: error})
  end

  @spec parse_phone(term()) :: {:ok, integer()} | {:error, :bad_phone_number}
  defp parse_phone("351#" <> national_number) do
    case Integer.parse(national_number) do
      {phone_number, ""} when byte_size(national_number) == 9 -> {:ok, phone_number}
      _invalid -> {:error, :bad_phone_number}
    end
  end

  defp parse_phone(_phone_number), do: {:error, :bad_phone_number}

  @spec parse_amount(term()) :: {:ok, pos_integer()} | {:error, :bad_amount}
  defp parse_amount(amount) do
    case Money.parse_euros(amount) do
      {:ok, amount_cents} when amount_cents > 0 -> {:ok, amount_cents}
      _invalid -> {:error, :bad_amount}
    end
  end
end
