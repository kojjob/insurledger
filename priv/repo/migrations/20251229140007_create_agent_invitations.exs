defmodule InsurLedger.Repo.Migrations.CreateAgentInvitations do
  use Ecto.Migration

  def change do
    # Invitation status enum
    execute(
      "CREATE TYPE invitation_status AS ENUM ('pending', 'accepted', 'expired', 'revoked')",
      "DROP TYPE invitation_status"
    )

    create table(:agent_invitations, primary_key: false) do
      add :id, :binary_id, primary_key: true

      # Broker who is sending the invitation
      add :broker_id, references(:brokers, type: :binary_id, on_delete: :delete_all), null: false

      # Invited person's contact information
      add :phone, :string, null: false
      add :email, :string
      add :first_name, :string, null: false
      add :last_name, :string, null: false

      # Preset commission rate for this agent
      add :commission_rate, :decimal, precision: 5, scale: 2, null: false, default: 15.00

      # Unique invitation token for acceptance
      add :token, :string, null: false

      # Status tracking
      add :status, :invitation_status, null: false, default: "pending"
      add :status_reason, :string

      # Expiration
      add :expires_at, :utc_datetime, null: false

      # Tracking
      add :sent_at, :utc_datetime
      add :accepted_at, :utc_datetime
      add :revoked_at, :utc_datetime

      # If accepted, link to the created agent
      add :agent_id, references(:agents, type: :binary_id, on_delete: :nilify_all)

      # Invitation message (optional custom message from broker)
      add :message, :text

      # Track how many times the invitation was resent
      add :resend_count, :integer, null: false, default: 0
      add :last_resent_at, :utc_datetime

      # Metadata for additional tracking
      add :metadata, :map, default: %{}

      timestamps(type: :utc_datetime)
    end

    # Token must be unique
    create unique_index(:agent_invitations, [:token])

    # Phone + broker combination should be unique for pending invitations
    create unique_index(:agent_invitations, [:broker_id, :phone],
      where: "status = 'pending'",
      name: :unique_pending_invitation_per_phone
    )

    # Index for broker queries - find all invitations for a broker
    create index(:agent_invitations, [:broker_id])

    # Index for status queries
    create index(:agent_invitations, [:status])

    # Index for expiration checks
    create index(:agent_invitations, [:expires_at, :status], where: "status = 'pending'")

    # Index for phone lookup (to check if already invited)
    create index(:agent_invitations, [:phone])

    # Index for agent lookup
    create index(:agent_invitations, [:agent_id])

    # Composite index for broker + status queries
    create index(:agent_invitations, [:broker_id, :status])
  end
end
