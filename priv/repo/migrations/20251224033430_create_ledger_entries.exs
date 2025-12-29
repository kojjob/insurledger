defmodule InsurLedger.Repo.Migrations.CreateLedgerEntries do
  use Ecto.Migration

  def change do
    create table(:ledger_entries, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :account_id, references(:ledger_accounts, type: :binary_id, on_delete: :restrict),
        null: false

      # Amount in pesewas: positive for credits, negative for debits
      add :amount, :bigint, null: false
      # Running balance after this entry (denormalized for quick lookups)
      add :balance_after, :bigint, null: false
      # Groups entries that belong to the same transaction (must sum to zero)
      add :transaction_id, :binary_id, null: false
      add :description, :string

      timestamps(type: :utc_datetime)
    end

    create index(:ledger_entries, [:account_id])
    create index(:ledger_entries, [:transaction_id])
    create index(:ledger_entries, [:inserted_at])

    # Composite index for efficient account statement queries
    create index(:ledger_entries, [:account_id, :inserted_at])
  end
end
