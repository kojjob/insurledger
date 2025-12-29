defmodule InsurLedger.Repo.Migrations.CreateMerchantPayments do
  use Ecto.Migration

  def change do
    create table(:merchant_payments, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :merchant_id, references(:merchants, type: :binary_id, on_delete: :restrict), null: false
      add :terminal_id, references(:terminals, type: :binary_id, on_delete: :restrict)
      add :customer_phone, :string, null: false
      add :amount, :integer, null: false
      add :currency, :string, null: false, default: "GHS"
      add :reference, :string, null: false
      add :status, :string, null: false, default: "pending"
      add :completed_at, :utc_datetime_usec
      add :failed_at, :utc_datetime_usec
      add :error_message, :string
      add :metadata, :map, default: %{}

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:merchant_payments, [:reference])
    create index(:merchant_payments, [:merchant_id])
    create index(:merchant_payments, [:terminal_id])
    create index(:merchant_payments, [:merchant_id, :status])
    create index(:merchant_payments, [:merchant_id, :inserted_at])

    # CHECK constraint for positive amounts
    execute(
      "ALTER TABLE merchant_payments ADD CONSTRAINT merchant_payments_amount_positive CHECK (amount > 0)",
      "ALTER TABLE merchant_payments DROP CONSTRAINT merchant_payments_amount_positive"
    )
  end
end
