defmodule InsurLedger.Repo.Migrations.CreateAgents do
  use Ecto.Migration

  def change do
    # Agent status enum
    execute(
      "CREATE TYPE agent_status AS ENUM ('pending_kyc', 'kyc_submitted', 'kyc_failed', 'active', 'suspended')",
      "DROP TYPE agent_status"
    )

    # KYC status enum for Smile Identity integration
    execute(
      "CREATE TYPE kyc_status AS ENUM ('not_started', 'pending', 'verified', 'failed', 'manual_review')",
      "DROP TYPE kyc_status"
    )

    create table(:agents, primary_key: false) do
      add :id, :binary_id, primary_key: true

      # User account relationship - the agent's login credentials
      add :user_id, references(:users, type: :binary_id, on_delete: :restrict), null: false

      # Broker relationship - which brokerage this agent belongs to
      add :broker_id, references(:brokers, type: :binary_id, on_delete: :restrict), null: false

      # Agent identification
      add :agent_code, :string, null: false

      # Personal information (may differ from user profile)
      add :first_name, :string, null: false
      add :last_name, :string, null: false
      add :phone, :string, null: false
      add :email, :string

      # Status tracking
      add :status, :agent_status, null: false, default: "pending_kyc"
      add :status_reason, :string

      # Commission configuration - set by broker, percentage of premium
      # e.g., 15.00 = 15% of premium goes to agent
      add :commission_rate, :decimal, precision: 5, scale: 2, null: false, default: 15.00

      # Paystack integration for direct payouts
      add :paystack_subaccount_code, :string

      # Link to ledger account for commission wallet
      add :commission_account_id, references(:ledger_accounts, type: :binary_id, on_delete: :restrict)

      # KYC verification (Smile Identity)
      add :kyc_status, :kyc_status, null: false, default: "not_started"
      add :kyc_reference, :string
      add :kyc_submitted_at, :utc_datetime
      add :kyc_verified_at, :utc_datetime
      add :kyc_data, :map, default: %{}

      # ID document information
      add :id_type, :string
      add :id_number, :string

      # Activation timestamps
      add :activated_at, :utc_datetime
      add :suspended_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    # Agent code must be unique
    create unique_index(:agents, [:agent_code])

    # User can only be one agent
    create unique_index(:agents, [:user_id])

    # Email should be unique if provided
    create unique_index(:agents, [:email], where: "email IS NOT NULL")

    # Paystack subaccount code should be unique if set
    create unique_index(:agents, [:paystack_subaccount_code], where: "paystack_subaccount_code IS NOT NULL")

    # KYC reference should be unique if set
    create unique_index(:agents, [:kyc_reference], where: "kyc_reference IS NOT NULL")

    # Index for broker queries - find all agents for a broker
    create index(:agents, [:broker_id])

    # Index for status queries
    create index(:agents, [:status])

    # Index for KYC status queries
    create index(:agents, [:kyc_status])

    # Index for commission account lookup
    create index(:agents, [:commission_account_id])

    # Composite index for broker + status queries
    create index(:agents, [:broker_id, :status])
  end
end
