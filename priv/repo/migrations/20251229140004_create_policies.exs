defmodule InsurLedger.Repo.Migrations.CreatePolicies do
  use Ecto.Migration

  def change do
    # Policy status enum - lifecycle from draft to active
    execute(
      "CREATE TYPE policy_status AS ENUM ('draft', 'pending_payment', 'paid', 'submitted', 'active', 'expired', 'cancelled', 'rejected')",
      "DROP TYPE policy_status"
    )

    # Policy type enum
    execute(
      "CREATE TYPE policy_type AS ENUM ('motor', 'health', 'life', 'property', 'travel', 'marine', 'other')",
      "DROP TYPE policy_type"
    )

    create table(:policies, primary_key: false) do
      add :id, :binary_id, primary_key: true

      # Relationships
      add :agent_id, references(:agents, type: :binary_id, on_delete: :restrict), null: false
      add :insurer_id, references(:insurers, type: :binary_id, on_delete: :restrict), null: false
      add :broker_id, references(:brokers, type: :binary_id, on_delete: :restrict), null: false

      # Policy identification
      add :policy_number, :string
      add :quote_reference, :string
      add :internal_reference, :string, null: false

      # Policy type and status
      add :policy_type, :policy_type, null: false
      add :status, :policy_status, null: false, default: "draft"
      add :status_reason, :string

      # Customer information
      add :customer_name, :string, null: false
      add :customer_phone, :string, null: false
      add :customer_email, :string
      add :customer_id_type, :string
      add :customer_id_number, :string
      add :customer_address, :text

      # Premium and coverage amounts (in smallest currency unit: pesewas/kobo)
      add :premium_amount, :bigint, null: false
      add :sum_insured, :bigint, null: false
      add :currency, :string, null: false, default: "GHS"

      # Coverage period
      add :cover_start_date, :date, null: false
      add :cover_end_date, :date, null: false

      # Policy-specific data (varies by policy type)
      # Motor: vehicle details, registration, etc.
      # Health: beneficiary details, medical history, etc.
      # Life: beneficiary details, sum assured breakdown, etc.
      add :policy_data, :map, null: false, default: %{}

      # Commission tracking (snapshot at time of policy creation)
      add :agent_commission_rate, :decimal, precision: 5, scale: 2, null: false
      add :broker_commission_rate, :decimal, precision: 5, scale: 2, null: false

      # Submission tracking
      add :submitted_at, :utc_datetime
      add :insurer_response, :map
      add :insurer_policy_id, :string

      # Document references
      add :documents, {:array, :map}, default: []

      # Expiry notification tracking
      add :expiry_notified_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    # Policy number should be unique if set
    create unique_index(:policies, [:policy_number], where: "policy_number IS NOT NULL")

    # Internal reference must be unique
    create unique_index(:policies, [:internal_reference])

    # Quote reference should be unique if set
    create unique_index(:policies, [:quote_reference], where: "quote_reference IS NOT NULL")

    # Index for agent queries - find all policies for an agent
    create index(:policies, [:agent_id])

    # Index for broker queries - find all policies under a broker
    create index(:policies, [:broker_id])

    # Index for insurer queries
    create index(:policies, [:insurer_id])

    # Index for status queries
    create index(:policies, [:status])

    # Index for policy type queries
    create index(:policies, [:policy_type])

    # Index for currency-based queries
    create index(:policies, [:currency])

    # Index for date range queries on coverage
    create index(:policies, [:cover_start_date, :cover_end_date])

    # Index for expiring policies
    create index(:policies, [:cover_end_date, :status])

    # Composite index for agent + status queries
    create index(:policies, [:agent_id, :status])

    # Composite index for broker + status queries
    create index(:policies, [:broker_id, :status])

    # Index for customer phone lookup
    create index(:policies, [:customer_phone])
  end
end
