defmodule InsurLedger.Repo.Migrations.CreatePayments do
  use Ecto.Migration

  def change do
    create table(:payments, primary_key: false) do
      add :id, :binary_id, primary_key: true

      # Payment type and rail
      add :type, :string, null: false
      add :rail, :string, null: false
      add :status, :string, default: "pending", null: false

      # Amount and currency
      add :amount, :integer, null: false
      add :currency, :string, default: "GHS", null: false

      # Source and destination
      add :source_phone, :string, null: false
      add :destination_phone, :string, null: false
      add :destination_country, :string

      # Transaction details
      add :description, :string
      add :reference, :string
      add :external_reference, :string
      add :idempotency_key, :string

      # Error tracking
      add :error_code, :string
      add :error_message, :string

      # FX fields for cross-border
      add :fx_rate, :decimal
      add :destination_amount, :integer
      add :destination_currency, :string

      # Timestamps
      add :completed_at, :utc_datetime
      add :failed_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    # Indexes for common queries
    create unique_index(:payments, [:reference])
    create unique_index(:payments, [:idempotency_key])
    create index(:payments, [:source_phone])
    create index(:payments, [:destination_phone])
    create index(:payments, [:status])
    create index(:payments, [:type])
    create index(:payments, [:inserted_at])
  end
end
