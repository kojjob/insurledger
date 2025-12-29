defmodule InsurLedger.Repo.Migrations.CreatePolicyPayments do
  use Ecto.Migration

  def change do
    # Payment status enum
    execute(
      "CREATE TYPE policy_payment_status AS ENUM ('pending', 'processing', 'success', 'failed', 'refunded', 'expired')",
      "DROP TYPE policy_payment_status"
    )

    # Payment method enum
    execute(
      "CREATE TYPE payment_method AS ENUM ('card', 'mobile_money', 'bank_transfer', 'ussd', 'qr')",
      "DROP TYPE payment_method"
    )

    create table(:policy_payments, primary_key: false) do
      add :id, :binary_id, primary_key: true

      # Policy relationship
      add :policy_id, references(:policies, type: :binary_id, on_delete: :restrict), null: false

      # Payment amount (in smallest currency unit: pesewas/kobo)
      add :amount, :bigint, null: false
      add :currency, :string, null: false, default: "GHS"

      # Payment status
      add :status, :policy_payment_status, null: false, default: "pending"
      add :status_reason, :string

      # Payment method used
      add :payment_method, :payment_method

      # Paystack integration
      add :paystack_reference, :string, null: false
      add :paystack_access_code, :string
      add :paystack_authorization_url, :string
      add :paystack_transaction_id, :string
      add :paystack_response, :map

      # Split payment configuration - how the premium is distributed
      # e.g., %{
      #   "agent" => %{"amount" => 15000, "subaccount" => "ACCT_xxx"},
      #   "broker" => %{"amount" => 1500, "subaccount" => "ACCT_yyy"},
      #   "platform" => %{"amount" => 2000},
      #   "insurer" => %{"amount" => 81500}
      # }
      add :split_config, :map, null: false, default: %{}

      # Calculated commission amounts (snapshot at payment time)
      add :agent_commission_amount, :bigint, null: false, default: 0
      add :broker_commission_amount, :bigint, null: false, default: 0
      add :platform_fee_amount, :bigint, null: false, default: 0
      add :insurer_amount, :bigint, null: false, default: 0

      # Customer payment details
      add :customer_email, :string
      add :customer_phone, :string
      add :customer_name, :string

      # Timestamps
      add :initiated_at, :utc_datetime
      add :paid_at, :utc_datetime
      add :failed_at, :utc_datetime
      add :refunded_at, :utc_datetime
      add :expires_at, :utc_datetime

      # Idempotency key for safe retries
      add :idempotency_key, :string

      # Metadata for additional tracking
      add :metadata, :map, default: %{}

      timestamps(type: :utc_datetime)
    end

    # Paystack reference must be unique
    create unique_index(:policy_payments, [:paystack_reference])

    # Idempotency key must be unique if set
    create unique_index(:policy_payments, [:idempotency_key], where: "idempotency_key IS NOT NULL")

    # Paystack transaction ID should be unique if set
    create unique_index(:policy_payments, [:paystack_transaction_id], where: "paystack_transaction_id IS NOT NULL")

    # Index for policy queries - find all payments for a policy
    create index(:policy_payments, [:policy_id])

    # Index for status queries
    create index(:policy_payments, [:status])

    # Index for currency-based queries
    create index(:policy_payments, [:currency])

    # Index for date range queries
    create index(:policy_payments, [:paid_at])
    create index(:policy_payments, [:initiated_at])

    # Composite index for policy + status queries
    create index(:policy_payments, [:policy_id, :status])

    # Index for pending payments that need expiry checks
    create index(:policy_payments, [:status, :expires_at], where: "status = 'pending'")
  end
end
