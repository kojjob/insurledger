defmodule InsurLedger.MerchantConsole.MerchantPayment do
  @moduledoc """
  Represents a payment received by a merchant.

  Payment lifecycle:
  - pending: Payment initiated, awaiting confirmation
  - completed: Payment successfully processed
  - failed: Payment failed (with error_message)
  - refunded: Payment was refunded to customer

  This tracks payments at the merchant console level for real-time
  display and statistics. The actual ledger entries are handled
  by the Ledger context.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @payment_statuses [:pending, :completed, :failed, :refunded]

  schema "merchant_payments" do
    field :customer_phone, :string
    field :amount, :integer
    field :currency, :string, default: "GHS"
    field :reference, :string
    field :status, Ecto.Enum, values: @payment_statuses, default: :pending
    field :completed_at, :utc_datetime_usec
    field :failed_at, :utc_datetime_usec
    field :error_message, :string
    field :metadata, :map, default: %{}

    # Settlement tracking
    field :settled_at, :utc_datetime

    belongs_to :merchant, InsurLedger.Merchants.Merchant
    belongs_to :terminal, InsurLedger.Merchants.Terminal
    belongs_to :settlement, InsurLedger.Settlements.Settlement

    timestamps(type: :utc_datetime_usec)
  end

  @doc """
  Changeset for creating a new merchant payment.
  """
  def changeset(payment, attrs) do
    payment
    |> cast(attrs, [
      :merchant_id,
      :terminal_id,
      :customer_phone,
      :amount,
      :currency,
      :reference,
      :status,
      :metadata
    ])
    |> validate_required([:merchant_id, :customer_phone, :amount, :currency, :reference])
    |> validate_number(:amount, greater_than: 0)
    |> validate_inclusion(:status, @payment_statuses)
    |> foreign_key_constraint(:merchant_id)
    |> foreign_key_constraint(:terminal_id)
    |> unique_constraint(:reference)
  end

  @doc """
  Changeset for marking a payment as completed.
  """
  def complete_changeset(payment) do
    now = DateTime.utc_now()

    payment
    |> change(status: :completed, completed_at: now)
  end

  @doc """
  Changeset for marking a payment as failed.
  """
  def fail_changeset(payment, error_message) do
    now = DateTime.utc_now()

    payment
    |> change(status: :failed, failed_at: now, error_message: error_message)
  end

  @doc """
  Changeset for marking a payment as refunded.
  """
  def refund_changeset(payment) do
    payment
    |> change(status: :refunded)
  end

  @doc """
  Changeset for marking a payment as settled (included in a settlement batch).
  """
  def settle_changeset(payment, settlement_id) do
    payment
    |> change(
      settlement_id: settlement_id,
      settled_at: DateTime.utc_now() |> DateTime.truncate(:second)
    )
  end

  @doc """
  Returns true if payment is in a terminal state.
  """
  def terminal_state?(%__MODULE__{status: status}) when status in [:completed, :failed, :refunded] do
    true
  end

  def terminal_state?(_), do: false
end
