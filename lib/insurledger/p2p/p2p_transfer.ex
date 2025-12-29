defmodule InsurLedger.P2P.P2PTransfer do
  @moduledoc """
  Schema for completed P2P transfers.

  Created atomically when an intent is committed.
  Links to the ledger transaction for audit trail.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @statuses ~w(committed reversed)

  @type t :: %__MODULE__{
          id: binary() | nil,
          intent_id: binary() | nil,
          ledger_tx_id: binary() | nil,
          status: String.t(),
          inserted_at: DateTime.t() | nil,
          updated_at: DateTime.t() | nil
        }

  schema "p2p_transfers" do
    field :intent_id, :binary_id
    field :ledger_tx_id, :binary_id
    field :status, :string, default: "committed"

    timestamps(type: :utc_datetime_usec)
  end

  @required_fields ~w(intent_id)a
  @optional_fields ~w(ledger_tx_id status)a

  def changeset(transfer, attrs) do
    transfer
    |> cast(attrs, @required_fields ++ @optional_fields)
    |> validate_required(@required_fields)
    |> validate_inclusion(:status, @statuses)
    |> unique_constraint(:intent_id)
  end

  @doc """
  Changeset for reversing a transfer.
  """
  def reverse_changeset(transfer) do
    transfer
    |> change(status: "reversed")
  end

  def statuses, do: @statuses
end
