defmodule InsurLedger.Repo.Migrations.CreatePaymentIntents do
  use Ecto.Migration

  def change do
    create table(:payment_intents, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :customer_id, references(:users, type: :binary_id, on_delete: :nothing), null: false
      add :merchant_id, references(:merchants, type: :binary_id, on_delete: :nothing), null: false
      add :terminal_id, references(:terminals, type: :binary_id, on_delete: :nothing), null: false
      add :location_id, references(:locations, type: :binary_id, on_delete: :nothing), null: false

      add :amount, :integer, null: false
      add :fee, :integer, null: false
      add :total, :integer, null: false
      add :reference, :string, null: false
      add :qr_type, :string, null: false
      add :qr_reference, :string
      add :status, :string, null: false, default: "pending"
      add :expires_at, :utc_datetime, null: false
      add :completed_at, :utc_datetime
      add :failure_reason, :string

      timestamps(type: :utc_datetime)
    end

    # Unique reference for idempotency
    create unique_index(:payment_intents, [:reference])

    # Quick lookup by customer
    create index(:payment_intents, [:customer_id])

    # Find pending intents that need expiration
    create index(:payment_intents, [:status, :expires_at])

    # Merchant reporting
    create index(:payment_intents, [:merchant_id, :status])

    # Terminal-level reporting
    create index(:payment_intents, [:terminal_id, :inserted_at])

    # Ensure amount and fee are positive
    create constraint(:payment_intents, :amount_must_be_positive, check: "amount > 0")
    create constraint(:payment_intents, :fee_must_be_non_negative, check: "fee >= 0")
    create constraint(:payment_intents, :total_must_equal_amount_plus_fee, check: "total = amount + fee")
  end
end
