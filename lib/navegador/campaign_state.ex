defmodule Navegador.CampaignState do
  @moduledoc false

  use Ecto.Schema

  @primary_key {:id, :integer, autogenerate: false}

  @type t() :: %__MODULE__{
          id: pos_integer(),
          donated_external_cents: non_neg_integer(),
          inserted_at: DateTime.t() | nil,
          updated_at: DateTime.t() | nil
        }

  schema "campaign_state" do
    field :donated_external_cents, :integer, default: 0
    timestamps(type: :utc_datetime_usec)
  end
end
