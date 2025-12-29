defmodule InsurLedger.Ledger.Entry do
  @moduledoc """
  Represents an immutable ledger entry (journal entry) in the double-entry system.

  Entries are never modified or deleted - they form an append-only audit trail.
  Each entry records:
  - The account affected
  - The amount (positive for credits, negative for debits)
  - The running balance after the entry
  - The transaction_id grouping related entries (e.g., a transfer creates two entries)
  - A description for audit purposes

  In a balanced transaction, the sum of all entries with the same transaction_id
  must equal zero (debits = credits).
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "ledger_entries" do
    field :amount, :integer
    field :balance_after, :integer
    field :transaction_id, :binary_id
    field :description, :string

    belongs_to :account, InsurLedger.Ledger.Account

    timestamps(type: :utc_datetime)
  end

  @doc false
  def changeset(entry, attrs) do
    entry
    |> cast(attrs, [:account_id, :amount, :balance_after, :transaction_id, :description])
    |> validate_required([:account_id, :amount, :balance_after, :transaction_id])
    |> validate_number(:amount, not_equal_to: 0)
    |> foreign_key_constraint(:account_id)
  end
end
