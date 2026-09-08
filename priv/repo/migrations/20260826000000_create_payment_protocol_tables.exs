defmodule Navegador.Repo.Migrations.CreatePaymentProtocolTables do
  use Ecto.Migration

  @spec change() :: :ok
  def change do
    create table(:donations) do
      add :mobile_number, :string, null: false

      add :amount_cents, :integer,
        null: false,
        check: %{name: "donations_positive_amount", expr: "amount_cents > 0"}

      add :currency, :string, null: false, default: "EUR"
      add :merchant_account, :string, null: false
      add :payment_method, :string, null: false, default: "MBWAY"

      add :state, :string,
        null: false,
        default: "unknown",
        check: %{
          name: "donations_valid_state",
          expr: "state IN ('unknown', 'pending', 'unsuccessful', 'declined', 'paid')"
        }

      add :status_reason, :string
      add :request_id, :string
      add :paid_at, :utc_datetime_usec

      timestamps(type: :utc_datetime_usec)
    end

    create index(:donations, [:state])
    create index(:donations, [:request_id])

    create table(:campaign_state, primary_key: false) do
      add :id, :integer, primary_key: true

      add :donated_external_cents, :integer,
        null: false,
        default: 0,
        check: %{
          name: "campaign_state_non_negative_external",
          expr: "donated_external_cents >= 0"
        }

      timestamps(type: :utc_datetime_usec)
    end

    execute(
      "INSERT INTO campaign_state " <>
        "(id, donated_external_cents, inserted_at, updated_at) " <>
        "VALUES (1, 0, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)",
      "DELETE FROM campaign_state WHERE id = 1"
    )
  end
end
