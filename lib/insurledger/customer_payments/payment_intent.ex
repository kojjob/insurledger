defmodule InsurLedger.CustomerPayments.PaymentIntent do
  @moduledoc """
  Represents a customer's intent to make a payment.

  Payment intents are created when a customer scans a QR code and initiates payment.
  They must be confirmed with PIN within the expiry window (default 5 minutes).

  State machine:
  - pending: Initial state, awaiting PIN confirmation
  - completed: Payment executed successfully
  - expired: Intent expired without confirmation
  - failed: Payment execution failed
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "payment_intents" do
    field :amount, :integer
    field :fee, :integer
    field :total, :integer
    field :reference, :string
    field :qr_type, Ecto.Enum, values: [:static, :dynamic]
    field :qr_reference, :string
    field :status, Ecto.Enum, values: [:pending, :completed, :expired, :failed], default: :pending
    field :expires_at, :utc_datetime
    field :completed_at, :utc_datetime
    field :failure_reason, :string

    belongs_to :customer, InsurLedger.Accounts.User, foreign_key: :customer_id
    belongs_to :merchant, InsurLedger.Merchants.Merchant
    belongs_to :terminal, InsurLedger.Merchants.Terminal
    belongs_to :location, InsurLedger.Merchants.Location

    timestamps(type: :utc_datetime)
  end

  @required_fields ~w(customer_id merchant_id terminal_id location_id amount fee total reference qr_type status expires_at)a
  @optional_fields ~w(qr_reference completed_at failure_reason)a

  @doc """
  Creates a changeset for a new payment intent.
  """
  def changeset(payment_intent, attrs) do
    payment_intent
    |> cast(attrs, @required_fields ++ @optional_fields)
    |> validate_required(@required_fields)
    |> validate_number(:amount, greater_than: 0)
    |> validate_number(:fee, greater_than_or_equal_to: 0)
    |> validate_number(:total, greater_than: 0)
    |> validate_total_equals_amount_plus_fee()
    |> foreign_key_constraint(:customer_id)
    |> foreign_key_constraint(:merchant_id)
    |> foreign_key_constraint(:terminal_id)
    |> foreign_key_constraint(:location_id)
    |> unique_constraint(:reference)
  end

  @doc """
  Marks a payment intent as completed.
  """
  def complete_changeset(payment_intent) do
    payment_intent
    |> change(%{
      status: :completed,
      completed_at: DateTime.utc_now() |> DateTime.truncate(:second)
    })
  end

  @doc """
  Marks a payment intent as expired.
  """
  def expire_changeset(payment_intent) do
    payment_intent
    |> change(%{status: :expired})
  end

  @doc """
  Marks a payment intent as failed with a reason.
  """
  def fail_changeset(payment_intent, reason) do
    payment_intent
    |> change(%{
      status: :failed,
      failure_reason: reason
    })
  end

  defp validate_total_equals_amount_plus_fee(changeset) do
    amount = get_field(changeset, :amount) || 0
    fee = get_field(changeset, :fee) || 0
    total = get_field(changeset, :total) || 0

    if total == amount + fee do
      changeset
    else
      add_error(changeset, :total, "must equal amount plus fee")
    end
  end
end
