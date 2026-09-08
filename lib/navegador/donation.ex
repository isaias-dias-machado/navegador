defmodule Navegador.Donation do
  @moduledoc false

  use Ecto.Schema

  import Ecto.Changeset

  @type t() :: %__MODULE__{
          id: pos_integer() | nil,
          mobile_number: String.t(),
          amount_cents: pos_integer(),
          currency: String.t(),
          merchant_account: String.t(),
          payment_method: String.t(),
          state: Navegador.request_state(),
          status_reason: String.t() | nil,
          request_id: String.t() | nil,
          paid_at: DateTime.t() | nil,
          inserted_at: DateTime.t() | nil,
          updated_at: DateTime.t() | nil
        }

  schema "donations" do
    field :mobile_number, :string
    field :amount_cents, :integer
    field :currency, :string, default: "EUR"
    field :merchant_account, :string
    field :payment_method, :string, default: "MBWAY"

    field :state, Ecto.Enum,
      values: [:unknown, :pending, :unsuccessful, :declined, :paid],
      default: :unknown

    field :status_reason, :string
    field :request_id, :string
    field :paid_at, :utc_datetime_usec

    timestamps(type: :utc_datetime_usec)
  end

  @spec intent_changeset(String.t(), pos_integer(), String.t()) :: Ecto.Changeset.t()
  def intent_changeset(mobile_number, amount_cents, merchant_account) do
    %__MODULE__{}
    |> change(
      mobile_number: mobile_number,
      amount_cents: amount_cents,
      merchant_account: merchant_account
    )
    |> validate_required([
      :mobile_number,
      :amount_cents,
      :currency,
      :merchant_account,
      :payment_method,
      :state
    ])
    |> validate_number(:amount_cents, greater_than: 0)
    |> check_constraint(:amount_cents, name: :donations_positive_amount)
    |> check_constraint(:state, name: :donations_valid_state)
  end
end
