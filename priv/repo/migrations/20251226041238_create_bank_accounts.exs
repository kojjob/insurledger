defmodule InsurLedger.Repo.Migrations.CreateBankAccounts do
  use Ecto.Migration

  def change do
    create table(:bank_accounts, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :merchant_id, references(:merchants, type: :binary_id, on_delete: :delete_all), null: false

      # Bank account details
      add :account_name, :string, null: false
      add :account_number, :string, null: false
      add :bank_code, :string, null: false
      add :bank_name, :string
      add :branch, :string

      # Account type (bank, mobile_money)
      add :account_type, :string, default: "bank"

      # For mobile money accounts
      add :mobile_network, :string

      # Status and flags
      add :is_primary, :boolean, default: false
      add :is_verified, :boolean, default: false
      add :verified_at, :utc_datetime

      # Metadata
      add :metadata, :map, default: %{}

      timestamps()
    end

    create index(:bank_accounts, [:merchant_id])
    create index(:bank_accounts, [:merchant_id, :is_primary])
    create unique_index(:bank_accounts, [:merchant_id, :account_number, :bank_code])
  end
end
