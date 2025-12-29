defmodule InsurLedger.Repo.Migrations.CreateSettlements do
  use Ecto.Migration

  def change do
    create table(:settlements, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :merchant_id, references(:merchants, type: :binary_id, on_delete: :restrict), null: false
      add :bank_account_id, references(:bank_accounts, type: :binary_id, on_delete: :restrict), null: false

      # Settlement details
      add :amount, :integer, null: false  # Amount in pesewas (net after fees)
      add :gross_amount, :integer, null: false  # Gross before fees
      add :fees_amount, :integer, null: false  # Total fees deducted
      add :payment_count, :integer, null: false, default: 0

      # Status tracking
      add :status, :string, null: false, default: "pending"
      # pending -> processing -> completed/failed

      # External reference (from bank/payment provider)
      add :external_reference, :string
      add :failure_reason, :string

      # Timestamps for status changes
      add :processed_at, :utc_datetime
      add :completed_at, :utc_datetime

      # Period this settlement covers
      add :period_start, :utc_datetime, null: false
      add :period_end, :utc_datetime, null: false

      # Metadata for additional info
      add :metadata, :map, default: %{}

      timestamps()
    end

    create index(:settlements, [:merchant_id])
    create index(:settlements, [:merchant_id, :status])
    create index(:settlements, [:bank_account_id])
    create index(:settlements, [:inserted_at])

    # Add settled_at to merchant_payments to track which payments are in which settlement
    alter table(:merchant_payments) do
      add :settlement_id, references(:settlements, type: :binary_id, on_delete: :nilify_all)
      add :settled_at, :utc_datetime
    end

    create index(:merchant_payments, [:settlement_id])
    create index(:merchant_payments, [:merchant_id, :settled_at])
  end
end
