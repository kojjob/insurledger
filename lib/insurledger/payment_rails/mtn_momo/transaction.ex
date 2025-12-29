defmodule InsurLedger.PaymentRails.MtnMomo.Transaction do
  @moduledoc """
  Represents an MTN MoMo transaction (payment request or transfer).

  ## Transaction Types

  - `:collection` - Request to Pay (receiving money from customer)
  - `:disbursement` - Transfer (sending money to recipient)

  ## Status Flow

  1. `pending` - Transaction initiated, awaiting user confirmation
  2. `successful` - Transaction completed successfully
  3. `failed` - Transaction failed (see failure_reason)
  4. `expired` - Transaction expired before completion
  5. `rejected` - User rejected the transaction

  ## Fields

  - `reference_id` - UUID generated for API tracking
  - `external_id` - Your internal reference ID
  - `type` - :collection or :disbursement
  - `status` - Current transaction status
  - `amount` - Amount in pesewas
  - `currency` - Currency code (GHS)
  - `financial_transaction_id` - MTN's transaction ID (set on completion)
  - `failure_reason` - Error code if failed
  - `payer_phone` - Phone number of payer (for collection)
  - `payee_phone` - Phone number of payee (for disbursement)
  - `created_at` - When transaction was initiated
  - `completed_at` - When transaction completed
  """

  @type status :: :pending | :successful | :failed | :expired | :rejected | :unknown
  @type transaction_type :: :collection | :disbursement

  @type t :: %__MODULE__{
          reference_id: String.t() | nil,
          external_id: String.t() | nil,
          type: transaction_type() | nil,
          status: status(),
          amount: integer() | nil,
          currency: String.t() | nil,
          financial_transaction_id: String.t() | nil,
          failure_reason: String.t() | nil,
          payer_phone: String.t() | nil,
          payee_phone: String.t() | nil,
          created_at: DateTime.t() | nil,
          completed_at: DateTime.t() | nil
        }

  defstruct [
    :reference_id,
    :external_id,
    :type,
    :amount,
    :currency,
    :financial_transaction_id,
    :failure_reason,
    :payer_phone,
    :payee_phone,
    :created_at,
    :completed_at,
    status: :pending
  ]

  @doc """
  Checks if the transaction completed successfully.
  """
  def successful?(%__MODULE__{status: :successful}), do: true
  def successful?(_), do: false

  @doc """
  Checks if the transaction failed.
  """
  def failed?(%__MODULE__{status: :failed}), do: true
  def failed?(_), do: false

  @doc """
  Checks if the transaction is still pending.
  """
  def pending?(%__MODULE__{status: :pending}), do: true
  def pending?(_), do: false

  @doc """
  Checks if the transaction is in a terminal state (no longer pending).
  """
  def terminal?(%__MODULE__{status: status}) when status in [:successful, :failed, :expired, :rejected] do
    true
  end

  def terminal?(_), do: false
end
