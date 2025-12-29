defmodule InsurLedger.Settlements.Settlement do
  @moduledoc """
  Schema for settlement batches.

  A settlement represents a batch of payments that will be paid out to a merchant.
  Tracks the full lifecycle from creation through processing to completion or failure.
  """

  use Ecto.Schema
  import Ecto.Changeset

  alias InsurLedger.Merchants.Merchant
  alias InsurLedger.Settlements.BankAccount
  alias InsurLedger.MerchantConsole.MerchantPayment

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @statuses [:pending, :processing, :completed, :failed, :cancelled]

  schema "settlements" do
    belongs_to :merchant, Merchant
    belongs_to :bank_account, BankAccount

    has_many :payments, MerchantPayment

    # Settlement amounts (in pesewas)
    field :amount, :integer  # Net amount to be paid out
    field :gross_amount, :integer  # Total before fees
    field :fees_amount, :integer  # Fees deducted
    field :payment_count, :integer, default: 0

    # Status
    field :status, Ecto.Enum, values: @statuses, default: :pending

    # External reference from payment provider
    field :external_reference, :string
    field :failure_reason, :string

    # Timestamps
    field :processed_at, :utc_datetime
    field :completed_at, :utc_datetime

    # Period covered
    field :period_start, :utc_datetime
    field :period_end, :utc_datetime

    # Metadata
    field :metadata, :map, default: %{}

    timestamps()
  end

  @doc """
  Changeset for creating a new settlement.
  """
  def changeset(settlement, attrs) do
    settlement
    |> cast(attrs, [
      :merchant_id,
      :bank_account_id,
      :amount,
      :gross_amount,
      :fees_amount,
      :payment_count,
      :status,
      :period_start,
      :period_end,
      :metadata
    ])
    |> validate_required([
      :merchant_id,
      :bank_account_id,
      :amount,
      :gross_amount,
      :fees_amount,
      :period_start,
      :period_end
    ])
    |> validate_inclusion(:status, @statuses)
    |> validate_number(:amount, greater_than: 0)
    |> validate_number(:gross_amount, greater_than: 0)
    |> validate_number(:fees_amount, greater_than_or_equal_to: 0)
    |> foreign_key_constraint(:merchant_id)
    |> foreign_key_constraint(:bank_account_id)
  end

  @doc """
  Changeset for updating settlement status to processing.
  """
  def process_changeset(settlement) do
    settlement
    |> change(status: :processing, processed_at: DateTime.utc_now() |> DateTime.truncate(:second))
  end

  @doc """
  Changeset for marking settlement as completed.
  """
  def complete_changeset(settlement, external_reference) do
    settlement
    |> change(
      status: :completed,
      completed_at: DateTime.utc_now() |> DateTime.truncate(:second),
      external_reference: external_reference
    )
  end

  @doc """
  Changeset for marking settlement as failed.
  """
  def fail_changeset(settlement, reason) do
    settlement
    |> change(status: :failed, failure_reason: reason)
  end

  @doc """
  Changeset for cancelling a settlement.
  """
  def cancel_changeset(settlement) do
    settlement
    |> change(status: :cancelled)
  end

  @doc """
  Returns the list of valid statuses.
  """
  def statuses, do: @statuses
end
