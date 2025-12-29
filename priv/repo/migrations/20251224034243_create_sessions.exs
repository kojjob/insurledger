defmodule InsurLedger.Repo.Migrations.CreateSessions do
  use Ecto.Migration

  def change do
    create table(:sessions, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :device_id, references(:devices, type: :binary_id, on_delete: :delete_all), null: false

      # JWT token identifier for revocation
      add :token_jti, :string, null: false

      # Session validity
      add :expires_at, :utc_datetime, null: false
      add :revoked_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    # JTI must be unique for token lookup
    create unique_index(:sessions, [:token_jti])

    # Index for user's sessions
    create index(:sessions, [:user_id])

    # Index for device's sessions
    create index(:sessions, [:device_id])

    # Index for cleanup of expired sessions
    create index(:sessions, [:expires_at])
  end
end
