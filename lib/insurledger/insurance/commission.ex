defmodule InsurLedger.Insurance.Commission do
  @moduledoc """
  Represents a commission earned from an insurance policy payment.

  A commission is created when a policy payment is successfully processed.
  Each payment can generate multiple commissions for different recipients:
  - Agent: The insurance agent who sold the policy
  - Broker: The broker organization the agent belongs to
  - Platform: InsurLedger's platform fee

  Commission lifecycle:
  - pending: Commission calculated but not yet credited (awaiting payment confirmation)
  - credited: Added to recipient's ledger account (available for withdrawal)
  - settled: Paid out to recipient's bank account
  - reversed: Undone due to payment refund or cancellation

  The rate field stores the percentage used to calculate this commission,
  and base_amount stores the amount the rate was applied to (usually premium).
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @commission_statuses [:pending, :credited, :settled, :reversed]
  @recipient_types [:agent, :broker, :platform]
  @supported_currencies ["GHS", "NGN"]

  schema "commissions" do
    # Commission amount (in smallest currency unit: pesewas/kobo)
    field :amount, :integer
    field :currency, :string, default: "GHS"

    # Rate applied (percentage, e.g., 15.00 = 15%)
    field :rate, :decimal

    # Base amount the rate was applied to (usually premium)
    field :base_amount, :integer

    # Recipient information (polymorphic)
    field :recipient_type, Ecto.Enum, values: @recipient_types
    field :recipient_id, :binary_id

    # Status tracking
    field :status, Ecto.Enum, values: @commission_statuses, default: :pending
    field :status_reason, :string

    # Lifecycle timestamps
    field :credited_at, :utc_datetime
    field :settled_at, :utc_datetime
    field :reversed_at, :utc_datetime

    # Metadata for additional tracking
    field :metadata, :map, default: %{}

    # Relationships
    belongs_to :policy_payment, InsurLedger.Insurance.PolicyPayment
    belongs_to :policy, InsurLedger.Insurance.Policy
    belongs_to :ledger_entry, InsurLedger.Ledger.Entry
    belongs_to :settlement, InsurLedger.Settlements.Settlement

    timestamps(type: :utc_datetime)
  end

  @doc """
  Changeset for creating a new commission record.
  """
  def create_changeset(commission, attrs) do
    commission
    |> cast(attrs, [
      :policy_payment_id,
      :policy_id,
      :recipient_type,
      :recipient_id,
      :amount,
      :currency,
      :rate,
      :base_amount,
      :metadata
    ])
    |> validate_required([
      :policy_payment_id,
      :policy_id,
      :recipient_type,
      :recipient_id,
      :amount,
      :currency,
      :rate,
      :base_amount
    ])
    |> validate_inclusion(:currency, @supported_currencies)
    |> validate_inclusion(:recipient_type, @recipient_types)
    |> validate_amount(:amount)
    |> validate_amount(:base_amount)
    |> validate_rate()
    |> foreign_key_constraint(:policy_payment_id)
    |> foreign_key_constraint(:policy_id)
  end

  @doc """
  Changeset for marking commission as credited.

  This is called when the commission is added to the recipient's ledger account.
  """
  def credit_changeset(commission, ledger_entry_id) do
    if commission.status != :pending do
      commission
      |> change()
      |> add_error(:status, "can only credit a pending commission")
    else
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      commission
      |> change(
        status: :credited,
        ledger_entry_id: ledger_entry_id,
        credited_at: now
      )
      |> foreign_key_constraint(:ledger_entry_id)
    end
  end

  @doc """
  Changeset for marking commission as settled.

  This is called when the commission is paid out to the recipient's bank account.
  """
  def settle_changeset(commission, settlement_id) do
    if commission.status != :credited do
      commission
      |> change()
      |> add_error(:status, "can only settle a credited commission")
    else
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      commission
      |> change(
        status: :settled,
        settlement_id: settlement_id,
        settled_at: now
      )
      |> foreign_key_constraint(:settlement_id)
    end
  end

  @doc """
  Changeset for reversing a commission.

  This is called when the underlying payment is refunded.
  Can reverse from pending or credited status.
  """
  def reverse_changeset(commission, reason) do
    if commission.status in [:settled, :reversed] do
      commission
      |> change()
      |> add_error(:status, "cannot reverse a #{commission.status} commission")
    else
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      commission
      |> change(
        status: :reversed,
        status_reason: reason,
        reversed_at: now
      )
    end
  end

  @doc """
  Returns true if the commission has been credited to the recipient.
  """
  def credited?(%__MODULE__{status: status}) when status in [:credited, :settled], do: true
  def credited?(_), do: false

  @doc """
  Returns true if the commission has been settled (paid out).
  """
  def settled?(%__MODULE__{status: :settled}), do: true
  def settled?(_), do: false

  @doc """
  Returns true if the commission is in a terminal state.
  """
  def terminal?(%__MODULE__{status: status}) when status in [:settled, :reversed], do: true
  def terminal?(_), do: false

  @doc """
  Returns true if the commission is still pending.
  """
  def pending?(%__MODULE__{status: :pending}), do: true
  def pending?(_), do: false

  @doc """
  Returns true if the commission was reversed.
  """
  def reversed?(%__MODULE__{status: :reversed}), do: true
  def reversed?(_), do: false

  @doc """
  Returns true if the commission can be credited.
  """
  def creditable?(%__MODULE__{status: :pending}), do: true
  def creditable?(_), do: false

  @doc """
  Returns true if the commission can be settled.
  """
  def settleable?(%__MODULE__{status: :credited}), do: true
  def settleable?(_), do: false

  @doc """
  Returns true if the commission can be reversed.
  """
  def reversible?(%__MODULE__{status: status}) when status in [:pending, :credited], do: true
  def reversible?(_), do: false

  @doc """
  Returns the list of valid commission statuses.
  """
  def valid_statuses, do: @commission_statuses

  @doc """
  Returns the list of valid recipient types.
  """
  def valid_recipient_types, do: @recipient_types

  @doc """
  Formats the amount for display (converts from pesewas/kobo to cedis/naira).
  """
  def formatted_amount(%__MODULE__{amount: amount, currency: currency}) do
    major_amount = amount / 100
    symbol = currency_symbol(currency)
    "#{symbol}#{:erlang.float_to_binary(major_amount, decimals: 2)}"
  end

  # Private helpers

  defp validate_amount(changeset, field) do
    amount = get_change(changeset, field)

    if is_nil(amount) do
      changeset
    else
      if amount >= 0 do
        changeset
      else
        add_error(changeset, field, "must be non-negative")
      end
    end
  end

  defp validate_rate(changeset) do
    rate = get_change(changeset, :rate)

    if is_nil(rate) do
      changeset
    else
      changeset
      |> validate_number(:rate,
        greater_than_or_equal_to: 0,
        less_than_or_equal_to: 100,
        message: "must be between 0 and 100"
      )
    end
  end

  defp currency_symbol("GHS"), do: "GH₵"
  defp currency_symbol("NGN"), do: "₦"
  defp currency_symbol(_), do: ""
end
