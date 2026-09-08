defmodule Navegador.PaymentFixtures do
  @moduledoc false

  alias Ecto.Changeset
  alias Navegador.{Donation, Repo}

  @spec donation(map()) :: Donation.t()
  def donation(attributes \\ %{}) do
    mobile_number = Map.get(attributes, :mobile_number, "351#912345678")
    amount_cents = Map.get(attributes, :amount_cents, 1_000)
    merchant_account = Map.get(attributes, :merchant_account, "test-mbway-key")

    additional_attributes =
      Map.take(attributes, [
        :currency,
        :paid_at,
        :payment_method,
        :request_id,
        :state,
        :status_reason
      ])

    mobile_number
    |> Donation.intent_changeset(amount_cents, merchant_account)
    |> Changeset.change(additional_attributes)
    |> Repo.insert!()
  end
end
