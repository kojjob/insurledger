defmodule InsurLedger.Repo.Migrations.CreateAuditLogs do
  use Ecto.Migration

  def change do
    # ===========================================
    # Audit Logs - Immutable record of sensitive operations
    # ===========================================
    create table(:audit_logs, primary_key: false) do
      add :id, :binary_id, primary_key: true

      # Who performed the action
      add :actor_type, :string, null: false  # "user", "system", "admin", "api"
      add :actor_id, :binary_id              # User ID, API key ID, etc.
      add :actor_ip, :string                 # IP address

      # What action was performed
      add :action, :string, null: false      # "payment.initiated", "user.login", etc.
      add :resource_type, :string, null: false  # "payment", "user", "merchant"
      add :resource_id, :binary_id           # ID of affected resource

      # Context and metadata
      add :metadata, :map, default: %{}      # Additional context (amounts, refs, etc.)
      add :device_fingerprint, :string       # Device ID if applicable
      add :session_id, :binary_id            # Session ID if applicable

      # Risk-related fields
      add :risk_score, :float                # Risk score at time of action
      add :risk_flags, {:array, :string}, default: []  # Risk flags triggered

      # Outcome
      add :result, :string, null: false      # "success", "failure", "blocked"
      add :failure_reason, :string           # If failed, why

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    # Indexes for common query patterns
    create index(:audit_logs, [:actor_type, :actor_id])
    create index(:audit_logs, [:resource_type, :resource_id])
    create index(:audit_logs, [:action])
    create index(:audit_logs, [:result])
    create index(:audit_logs, [:inserted_at])

    # ===========================================
    # Risk Limits - Per-user configurable limits
    # ===========================================
    create table(:risk_limits, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false

      # Transaction limits (in pesewas)
      add :single_transaction_limit, :integer, default: 500_000  # 5,000 GHS
      add :daily_limit, :integer, default: 2_000_000            # 20,000 GHS
      add :weekly_limit, :integer, default: 10_000_000          # 100,000 GHS
      add :monthly_limit, :integer, default: 50_000_000         # 500,000 GHS

      # Transaction count limits
      add :daily_transaction_count, :integer, default: 50
      add :weekly_transaction_count, :integer, default: 200

      # P2P-specific limits (usually lower)
      add :p2p_single_limit, :integer, default: 200_000        # 2,000 GHS
      add :p2p_daily_limit, :integer, default: 500_000         # 5,000 GHS

      # Cross-border limits
      add :cross_border_daily_limit, :integer, default: 500_000  # 5,000 GHS
      add :cross_border_monthly_limit, :integer, default: 5_000_000  # 50,000 GHS

      # Special flags
      add :is_high_risk, :boolean, default: false
      add :is_kyc_verified, :boolean, default: false
      add :is_premium, :boolean, default: false        # Premium users get higher limits

      # Manual overrides
      add :limit_multiplier, :decimal, default: 1.0   # Admin can boost/reduce limits
      add :override_reason, :string                   # Why override was applied
      add :override_expires_at, :utc_datetime         # Temporary overrides

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:risk_limits, [:user_id])

    # ===========================================
    # Velocity Tracking - Rolling window aggregates
    # ===========================================
    create table(:velocity_windows, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false

      # Window type determines the aggregation period
      add :window_type, :string, null: false  # "daily", "weekly", "monthly"
      add :window_key, :string, null: false   # "2024-12-24", "2024-W52", "2024-12"

      # Aggregated values
      add :total_amount, :integer, default: 0
      add :transaction_count, :integer, default: 0
      add :p2p_amount, :integer, default: 0
      add :p2p_count, :integer, default: 0
      add :cross_border_amount, :integer, default: 0
      add :cross_border_count, :integer, default: 0

      # Track high-value transactions
      add :largest_transaction, :integer, default: 0
      add :unique_recipients, {:array, :string}, default: []

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:velocity_windows, [:user_id, :window_type, :window_key])
    create index(:velocity_windows, [:user_id, :window_type])
    create index(:velocity_windows, [:window_key])

    # ===========================================
    # Blocked Entities - Blocklist for fraud prevention
    # ===========================================
    create table(:blocked_entities, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :entity_type, :string, null: false  # "phone", "device", "ip", "user"
      add :entity_value, :string, null: false
      add :reason, :string, null: false
      add :blocked_by, references(:users, type: :binary_id), null: true  # Admin who blocked
      add :expires_at, :utc_datetime                                     # Temporary blocks

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:blocked_entities, [:entity_type, :entity_value])
    create index(:blocked_entities, [:entity_type])
    create index(:blocked_entities, [:expires_at])
  end
end
