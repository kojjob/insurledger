defmodule InsurLedger.Repo.Migrations.CreateMerchants do
  use Ecto.Migration

  def change do
    create table(:merchants, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :merchant_code, :string, null: false
      add :business_name, :string, null: false
      add :business_type, :string, null: false

      add :status, :string, null: false, default: "pending_verification"
      add :status_reason, :string

      add :owner_id, references(:users, type: :binary_id, on_delete: :restrict), null: false
      add :owner_phone, :string, null: false
      add :owner_email, :string
      add :settlement_phone, :string
      add :tax_id, :string

      add :settlement_account_id, references(:ledger_accounts, type: :binary_id, on_delete: :restrict)
      add :verified_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:merchants, [:merchant_code])
    create index(:merchants, [:owner_id])
    create index(:merchants, [:settlement_account_id])
    create index(:merchants, [:status])
  end
end
