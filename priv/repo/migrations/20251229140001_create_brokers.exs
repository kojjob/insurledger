defmodule InsurLedger.Repo.Migrations.CreateBrokers do
  use Ecto.Migration

  def change do
    # Broker status enum
    execute(
      "CREATE TYPE broker_status AS ENUM ('pending_verification', 'active', 'suspended')",
      "DROP TYPE broker_status"
    )

    create table(:brokers, primary_key: false) do
      add :id, :binary_id, primary_key: true

      # Owner relationship - the user who owns/manages the brokerage
      add :owner_id, references(:users, type: :binary_id, on_delete: :restrict), null: false

      # Broker identification
      add :broker_code, :string, null: false
      add :business_name, :string, null: false

      # Status tracking
      add :status, :broker_status, null: false, default: "pending_verification"
      add :status_reason, :string

      # Contact information
      add :contact_phone, :string, null: false
      add :contact_email, :string

      # Business registration details
      add :business_registration_number, :string
      add :tax_id, :string

      # Paystack integration for commission payouts
      add :paystack_subaccount_code, :string

      # Commission configuration
      # Broker takes this percentage of agent commissions (e.g., 10.00 = 10%)
      add :broker_commission_rate, :decimal, precision: 5, scale: 2, null: false, default: 10.00

      # Link to ledger account for commission wallet
      add :commission_account_id, references(:ledger_accounts, type: :binary_id, on_delete: :restrict)

      # Multi-currency support
      add :preferred_currency, :string, null: false, default: "GHS"

      # Verification metadata
      add :verified_at, :utc_datetime
      add :verified_by, :string

      timestamps(type: :utc_datetime)
    end

    # Broker code must be unique
    create unique_index(:brokers, [:broker_code])

    # Owner can only have one brokerage
    create unique_index(:brokers, [:owner_id])

    # Email should be unique if provided
    create unique_index(:brokers, [:contact_email], where: "contact_email IS NOT NULL")

    # Paystack subaccount code should be unique if set
    create unique_index(:brokers, [:paystack_subaccount_code], where: "paystack_subaccount_code IS NOT NULL")

    # Index for status queries
    create index(:brokers, [:status])

    # Index for currency-based queries
    create index(:brokers, [:preferred_currency])

    # Index for commission account lookup
    create index(:brokers, [:commission_account_id])
  end
end
