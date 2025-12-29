defmodule InsurLedger.Repo.Migrations.CreateLedgerAccounts do
  use Ecto.Migration

  def change do
    # Create account type enum
    execute(
      "CREATE TYPE account_type AS ENUM ('asset', 'liability', 'equity', 'revenue', 'expense')",
      "DROP TYPE account_type"
    )

    create table(:ledger_accounts, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :code, :string, null: false
      add :name, :string, null: false
      add :account_type, :account_type, null: false
      add :currency, :string, null: false, default: "GHS"
      # Balance stored in pesewas (smallest unit), using bigint for precision
      add :balance, :bigint, null: false, default: 0
      add :locked_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:ledger_accounts, [:code])
    create index(:ledger_accounts, [:account_type])
    create index(:ledger_accounts, [:currency])

    # CHECK constraint: liability accounts (user wallets) cannot go negative
    # Asset accounts (cash on hand) can go negative during reconciliation
    # This is enforced at DB level for extra safety
    execute(
      """
      ALTER TABLE ledger_accounts
      ADD CONSTRAINT balance_non_negative
      CHECK (
        CASE
          WHEN account_type = 'liability' THEN balance >= 0
          ELSE true
        END
      )
      """,
      "ALTER TABLE ledger_accounts DROP CONSTRAINT balance_non_negative"
    )
  end
end
