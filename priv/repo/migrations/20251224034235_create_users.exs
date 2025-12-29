defmodule InsurLedger.Repo.Migrations.CreateUsers do
  use Ecto.Migration

  def change do
    # User status enum
    execute(
      "CREATE TYPE user_status AS ENUM ('pending_verification', 'active', 'suspended', 'locked', 'closed')",
      "DROP TYPE user_status"
    )

    create table(:users, primary_key: false) do
      add :id, :binary_id, primary_key: true

      # Phone is the primary identifier for Ghana mobile money
      add :phone, :string, null: false
      add :phone_verified_at, :utc_datetime

      # PIN authentication (hashed)
      add :pin_hash, :string, null: false
      add :pin_attempts, :integer, null: false, default: 0
      add :pin_locked_until, :utc_datetime

      # User profile
      add :first_name, :string
      add :last_name, :string

      # Account status
      add :status, :user_status, null: false, default: "pending_verification"
      add :status_reason, :string

      # Link to ledger wallet account
      add :wallet_account_id, references(:ledger_accounts, type: :binary_id, on_delete: :restrict)

      timestamps(type: :utc_datetime)
    end

    # Phone must be unique
    create unique_index(:users, [:phone])

    # Index for wallet lookup
    create index(:users, [:wallet_account_id])

    # Index for status queries
    create index(:users, [:status])
  end
end
