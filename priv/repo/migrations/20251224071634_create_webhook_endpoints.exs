defmodule InsurLedger.Repo.Migrations.CreateWebhookEndpoints do
  use Ecto.Migration

  def change do
    # Webhook endpoints configuration for merchants
    create table(:webhook_endpoints, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :merchant_id, references(:merchants, type: :binary_id, on_delete: :delete_all), null: false
      add :url, :string, null: false
      add :secret, :string, null: false
      add :description, :string
      add :enabled, :boolean, default: true, null: false

      # Event subscriptions (which events trigger this webhook)
      add :events, {:array, :string}, default: [], null: false

      # Health tracking
      add :consecutive_failures, :integer, default: 0, null: false
      add :disabled_at, :utc_datetime_usec
      add :last_success_at, :utc_datetime_usec
      add :last_failure_at, :utc_datetime_usec

      timestamps(type: :utc_datetime_usec)
    end

    create index(:webhook_endpoints, [:merchant_id])
    create index(:webhook_endpoints, [:merchant_id, :enabled])

    # Webhook delivery attempts for auditing and retries
    create table(:webhook_deliveries, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :webhook_endpoint_id, references(:webhook_endpoints, type: :binary_id, on_delete: :delete_all), null: false
      add :event_type, :string, null: false
      add :event_id, :binary_id, null: false
      add :payload, :map, null: false

      # Delivery status
      add :status, :string, default: "pending", null: false
      add :attempts, :integer, default: 0, null: false
      add :max_attempts, :integer, default: 5, null: false

      # Response tracking
      add :response_status, :integer
      add :response_body, :text
      add :response_headers, :map
      add :error_message, :text

      # Timing
      add :last_attempt_at, :utc_datetime_usec
      add :next_retry_at, :utc_datetime_usec
      add :completed_at, :utc_datetime_usec

      timestamps(type: :utc_datetime_usec)
    end

    create index(:webhook_deliveries, [:webhook_endpoint_id])
    create index(:webhook_deliveries, [:status])
    create index(:webhook_deliveries, [:event_type, :event_id])
    create index(:webhook_deliveries, [:next_retry_at], where: "status = 'pending' OR status = 'retrying'")

    # Constraint: valid delivery status
    create constraint(:webhook_deliveries, :valid_delivery_status,
      check: "status IN ('pending', 'delivered', 'failed', 'retrying')"
    )
  end
end
