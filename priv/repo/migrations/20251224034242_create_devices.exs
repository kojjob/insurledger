defmodule InsurLedger.Repo.Migrations.CreateDevices do
  use Ecto.Migration

  def change do
    # Device type enum
    execute(
      "CREATE TYPE device_type AS ENUM ('ios', 'android', 'web')",
      "DROP TYPE device_type"
    )

    # Device status enum
    execute(
      "CREATE TYPE device_status AS ENUM ('active', 'revoked')",
      "DROP TYPE device_status"
    )

    create table(:devices, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false

      # Device identification
      add :device_id, :string, null: false
      add :device_name, :string, null: false
      add :device_type, :device_type, null: false

      # Push notification token
      add :push_token, :string

      # Device binding status
      add :is_primary, :boolean, null: false, default: false
      add :status, :device_status, null: false, default: "active"

      # Timestamps for tracking
      add :bound_at, :utc_datetime, null: false
      add :last_seen_at, :utc_datetime, null: false

      timestamps(type: :utc_datetime)
    end

    # Each device can only be bound once per user
    create unique_index(:devices, [:user_id, :device_id])

    # Index for user's devices lookup
    create index(:devices, [:user_id])

    # Index for finding primary device
    create index(:devices, [:user_id, :is_primary])

    # Index for active devices
    create index(:devices, [:status])
  end
end
