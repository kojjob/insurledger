defmodule InsurLedger.Repo.Migrations.CreateCommissions do
  use Ecto.Migration

  def change do
    # Commission status enum
    execute(
      "CREATE TYPE commission_status AS ENUM ('pending', 'credited', 'settled', 'reversed')",
      "DROP TYPE commission_status"
    )

    # Commission recipient type enum
    execute(
      "CREATE TYPE commission_recipient_type AS ENUM ('agent', 'broker', 'platform')",
      "DROP TYPE commission_recipient_type"
    )

    create table(:commissions, primary_key: false) do
      add :id, :binary_id, primary_key: true

      # Payment relationship - which payment triggered this commission
      add :policy_payment_id, references(:policy_payments, type: :binary_id, on_delete: :restrict), null: false

      # Policy reference for easier querying
      add :policy_id, references(:policies, type: :binary_id, on_delete: :restrict), null: false

      # Recipient information (polymorphic - can be agent, broker, or platform)
      add :recipient_type, :commission_recipient_type, null: false
      add :recipient_id, :binary_id, null: false

      # Commission amount (in smallest currency unit: pesewas/kobo)
      add :amount, :bigint, null: false
      add :currency, :string, null: false, default: "GHS"

      # Rate applied to calculate this commission (e.g., 15.00 = 15%)
      add :rate, :decimal, precision: 5, scale: 2, null: false

      # Base amount the rate was applied to (usually premium)
      add :base_amount, :bigint, null: false

      # Status tracking
      add :status, :commission_status, null: false, default: "pending"
      add :status_reason, :string

      # Ledger integration - link to the ledger entry when credited
      add :ledger_entry_id, references(:ledger_entries, type: :binary_id, on_delete: :restrict)

      # Settlement tracking - for payout to bank accounts
      add :settlement_id, references(:settlements, type: :binary_id, on_delete: :restrict)
      add :settled_at, :utc_datetime

      # Timestamps for status changes
      add :credited_at, :utc_datetime
      add :reversed_at, :utc_datetime

      # Metadata for additional tracking
      add :metadata, :map, default: %{}

      timestamps(type: :utc_datetime)
    end

    # Index for payment queries - find all commissions for a payment
    create index(:commissions, [:policy_payment_id])

    # Index for policy queries - find all commissions for a policy
    create index(:commissions, [:policy_id])

    # Index for recipient queries - find all commissions for a recipient
    create index(:commissions, [:recipient_type, :recipient_id])

    # Index for status queries
    create index(:commissions, [:status])

    # Index for currency-based queries
    create index(:commissions, [:currency])

    # Index for ledger entry lookup
    create index(:commissions, [:ledger_entry_id])

    # Index for settlement lookup
    create index(:commissions, [:settlement_id])

    # Composite index for pending commissions by recipient (for settlement batching)
    create index(:commissions, [:recipient_type, :recipient_id, :status], where: "status = 'credited'")

    # Composite index for agent commission queries
    create index(:commissions, [:recipient_id, :status],
      where: "recipient_type = 'agent'",
      name: :commissions_agent_recipient_status_index
    )

    # Composite index for broker commission queries
    create index(:commissions, [:recipient_id, :status],
      where: "recipient_type = 'broker'",
      name: :commissions_broker_recipient_status_index
    )
  end
end
