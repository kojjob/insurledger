defmodule InsurLedger.Insurance.PolicyPayment do
  @moduledoc """
  Represents a payment for an insurance policy in the InsurLedger platform.

  A payment captures:
  - The premium amount and currency
  - Paystack transaction details for payment processing
  - Split configuration for commission distribution
  - Calculated commission amounts for all parties
  - Payment lifecycle tracking (initiated → success/failed)

  Payment lifecycle:
  - pending: Payment initialized, awaiting customer action
  - processing: Payment being processed by Paystack
  - success: Payment completed successfully
  - failed: Payment failed (declined, insufficient funds, etc.)
  - refunded: Payment was refunded
  - expired: Payment authorization expired

  Split payment flow:
  1. Agent creates policy, payment is initialized with split config
  2. Customer pays via Paystack (card, mobile money, etc.)
  3. Paystack splits payment automatically to subaccounts
  4. Webhook confirms success, commissions are recorded
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @payment_statuses [:pending, :processing, :success, :failed, :refunded, :expired]
  @payment_methods [:card, :mobile_money, :bank_transfer, :ussd, :qr]
  @supported_currencies ["GHS", "NGN"]

  schema "policy_payments" do
    # Payment amount (in smallest currency unit: pesewas/kobo)
    field :amount, :integer
    field :currency, :string, default: "GHS"

    # Payment status
    field :status, Ecto.Enum, values: @payment_statuses, default: :pending
    field :status_reason, :string

    # Payment method used
    field :payment_method, Ecto.Enum, values: @payment_methods

    # Paystack integration
    field :paystack_reference, :string
    field :paystack_access_code, :string
    field :paystack_authorization_url, :string
    field :paystack_transaction_id, :string
    field :paystack_response, :map

    # Split payment configuration
    # e.g., %{
    #   "agent" => %{"amount" => 15000, "subaccount" => "ACCT_xxx"},
    #   "broker" => %{"amount" => 1500, "subaccount" => "ACCT_yyy"},
    #   "platform" => %{"amount" => 2000},
    #   "insurer" => %{"amount" => 81500}
    # }
    field :split_config, :map, default: %{}

    # Calculated commission amounts (snapshot at payment time)
    field :agent_commission_amount, :integer, default: 0
    field :broker_commission_amount, :integer, default: 0
    field :platform_fee_amount, :integer, default: 0
    field :insurer_amount, :integer, default: 0

    # Customer payment details
    field :customer_email, :string
    field :customer_phone, :string
    field :customer_name, :string

    # Lifecycle timestamps
    field :initiated_at, :utc_datetime
    field :paid_at, :utc_datetime
    field :failed_at, :utc_datetime
    field :refunded_at, :utc_datetime
    field :expires_at, :utc_datetime

    # Idempotency key for safe retries
    field :idempotency_key, :string

    # Metadata for additional tracking
    field :metadata, :map, default: %{}

    # Relationships
    belongs_to :policy, InsurLedger.Insurance.Policy

    timestamps(type: :utc_datetime)
  end

  @doc """
  Changeset for initializing a new payment.
  """
  def create_changeset(payment, attrs) do
    payment
    |> cast(attrs, [
      :policy_id,
      :amount,
      :currency,
      :paystack_reference,
      :split_config,
      :agent_commission_amount,
      :broker_commission_amount,
      :platform_fee_amount,
      :insurer_amount,
      :customer_email,
      :customer_phone,
      :customer_name,
      :expires_at,
      :idempotency_key,
      :metadata
    ])
    |> validate_required([
      :policy_id,
      :amount,
      :currency,
      :paystack_reference,
      :split_config,
      :agent_commission_amount,
      :broker_commission_amount,
      :platform_fee_amount,
      :insurer_amount
    ])
    |> validate_inclusion(:currency, @supported_currencies)
    |> validate_amount(:amount)
    |> validate_commission_amounts()
    |> put_initiated_at()
    |> foreign_key_constraint(:policy_id)
    |> unique_constraint(:paystack_reference)
    |> unique_constraint(:idempotency_key)
  end

  @doc """
  Changeset for updating payment with Paystack initialization response.
  """
  def paystack_init_changeset(payment, attrs) do
    payment
    |> cast(attrs, [
      :paystack_access_code,
      :paystack_authorization_url,
      :paystack_response
    ])
    |> validate_required([:paystack_access_code, :paystack_authorization_url])
  end

  @doc """
  Changeset for marking payment as processing.
  """
  def processing_changeset(payment) do
    if payment.status != :pending do
      payment
      |> change()
      |> add_error(:status, "can only process a pending payment")
    else
      change(payment, status: :processing)
    end
  end

  @doc """
  Changeset for marking payment as successful.
  """
  def success_changeset(payment, attrs) do
    if payment.status not in [:pending, :processing] do
      payment
      |> change()
      |> add_error(:status, "can only mark pending or processing payment as success")
    else
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      payment
      |> cast(attrs, [
        :paystack_transaction_id,
        :paystack_response,
        :payment_method
      ])
      |> put_change(:status, :success)
      |> put_change(:paid_at, now)
    end
  end

  @doc """
  Changeset for marking payment as failed.
  """
  def failed_changeset(payment, reason, response \\ %{}) do
    if payment.status not in [:pending, :processing] do
      payment
      |> change()
      |> add_error(:status, "can only mark pending or processing payment as failed")
    else
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      payment
      |> change(
        status: :failed,
        status_reason: reason,
        paystack_response: response,
        failed_at: now
      )
    end
  end

  @doc """
  Changeset for marking payment as expired.
  """
  def expired_changeset(payment) do
    if payment.status != :pending do
      payment
      |> change()
      |> add_error(:status, "can only expire a pending payment")
    else
      change(payment, status: :expired, status_reason: "Payment authorization expired")
    end
  end

  @doc """
  Changeset for marking payment as refunded.
  """
  def refund_changeset(payment, reason, response \\ %{}) do
    if payment.status != :success do
      payment
      |> change()
      |> add_error(:status, "can only refund a successful payment")
    else
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      payment
      |> change(
        status: :refunded,
        status_reason: reason,
        paystack_response: Map.merge(payment.paystack_response || %{}, %{"refund" => response}),
        refunded_at: now
      )
    end
  end

  @doc """
  Returns true if payment was successful.
  """
  def successful?(%__MODULE__{status: :success}), do: true
  def successful?(_), do: false

  @doc """
  Returns true if payment is still pending.
  """
  def pending?(%__MODULE__{status: :pending}), do: true
  def pending?(_), do: false

  @doc """
  Returns true if payment is in a terminal state.
  """
  def terminal?(%__MODULE__{status: status}) when status in [:success, :failed, :refunded, :expired], do: true
  def terminal?(_), do: false

  @doc """
  Returns true if payment has expired.
  """
  def expired?(%__MODULE__{status: :expired}), do: true
  def expired?(%__MODULE__{expires_at: nil}), do: false
  def expired?(%__MODULE__{status: :pending, expires_at: expires_at}) do
    DateTime.compare(DateTime.utc_now(), expires_at) == :gt
  end
  def expired?(_), do: false

  @doc """
  Calculates the total of all split amounts.
  """
  def total_split_amount(%__MODULE__{} = payment) do
    payment.agent_commission_amount +
    payment.broker_commission_amount +
    payment.platform_fee_amount +
    payment.insurer_amount
  end

  @doc """
  Returns the list of valid payment statuses.
  """
  def valid_statuses, do: @payment_statuses

  @doc """
  Returns the list of valid payment methods.
  """
  def valid_payment_methods, do: @payment_methods

  # Private helpers

  defp validate_amount(changeset, field) do
    amount = get_change(changeset, field)

    if is_nil(amount) do
      changeset
    else
      if amount > 0 do
        changeset
      else
        add_error(changeset, field, "must be greater than 0")
      end
    end
  end

  defp validate_commission_amounts(changeset) do
    amount = get_field(changeset, :amount)
    agent = get_field(changeset, :agent_commission_amount) || 0
    broker = get_field(changeset, :broker_commission_amount) || 0
    platform = get_field(changeset, :platform_fee_amount) || 0
    insurer = get_field(changeset, :insurer_amount) || 0

    total = agent + broker + platform + insurer

    cond do
      is_nil(amount) ->
        changeset

      total != amount ->
        add_error(changeset, :split_config, "split amounts must equal total payment amount")

      agent < 0 or broker < 0 or platform < 0 or insurer < 0 ->
        add_error(changeset, :split_config, "split amounts must be non-negative")

      true ->
        changeset
    end
  end

  defp put_initiated_at(changeset) do
    if get_change(changeset, :initiated_at) do
      changeset
    else
      now = DateTime.utc_now() |> DateTime.truncate(:second)
      put_change(changeset, :initiated_at, now)
    end
  end
end
