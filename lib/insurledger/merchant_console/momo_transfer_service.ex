defmodule InsurLedger.MerchantConsole.MomoTransferService do
  @moduledoc """
  Service for handling MoMo transfers from the merchant dashboard.

  This service abstracts the complexity of the MTN MoMo API from the LiveView,
  handling token management, transfer initiation, and async status polling.

  ## Usage

      # Initiate a transfer
      {:ok, transfer} = MomoTransferService.initiate_transfer(%{
        merchant_id: "uuid",
        phone: "0241234567",
        amount: 5000,  # in pesewas
        reference: "MERCHANT-TXN-123"
      })

      # The service broadcasts status updates via PubSub to:
      # "merchant:{merchant_id}:momo_transfers"

  ## Development Mode

  In development, set `config :insurledger, :momo_sandbox, true` to use sandbox mode
  which simulates API responses without making real transfers.
  """

  alias InsurLedger.PaymentRails.MtnMomo
  alias InsurLedger.PaymentRails.MtnMomo.Transaction

  require Logger

  @pubsub InsurLedger.PubSub
  @poll_interval 3_000  # 3 seconds between status checks
  @max_poll_attempts 40  # Max 2 minutes of polling

  @type transfer_params :: %{
          merchant_id: String.t(),
          phone: String.t(),
          amount: pos_integer(),
          reference: String.t()
        }

  @type transfer_result :: {:ok, Transaction.t()} | {:error, atom() | String.t()}

  # ============================================================================
  # Public API
  # ============================================================================

  @doc """
  Initiates a MoMo transfer to a recipient.

  The transfer is processed asynchronously. Status updates are broadcast
  to the merchant's PubSub channel.

  ## Parameters

  - `params` - Map containing:
    - `merchant_id` - The merchant initiating the transfer
    - `phone` - Recipient phone number (Ghana format)
    - `amount` - Amount in pesewas (must be positive)
    - `reference` - Unique reference for this transfer

  ## Returns

  - `{:ok, transaction}` - Transfer initiated successfully
  - `{:error, reason}` - Transfer failed to initiate
  """
  @spec initiate_transfer(transfer_params()) :: transfer_result()
  def initiate_transfer(params) do
    if sandbox_mode?() do
      simulate_transfer(params)
    else
      execute_transfer(params)
    end
  end

  @doc """
  Validates a phone number for MoMo transfer eligibility.

  Returns `{:ok, formatted_phone}` if valid, `{:error, reason}` otherwise.
  """
  @spec validate_phone(String.t()) :: {:ok, String.t()} | {:error, String.t()}
  def validate_phone(phone) do
    formatted = MtnMomo.format_phone(phone)

    cond do
      String.length(formatted) < 12 ->
        {:error, "Phone number is too short"}

      not MtnMomo.valid_mtn_number?(formatted) ->
        {:error, "Not a valid MTN Ghana number"}

      true ->
        # Ensure international format with + prefix
        formatted_with_plus = if String.starts_with?(formatted, "+"), do: formatted, else: "+#{formatted}"
        {:ok, formatted_with_plus}
    end
  end

  @doc """
  Subscribes to MoMo transfer updates for a merchant.
  """
  def subscribe(merchant_id) do
    Phoenix.PubSub.subscribe(@pubsub, "merchant:#{merchant_id}:momo_transfers")
  end

  @doc """
  Unsubscribes from MoMo transfer updates.
  """
  def unsubscribe(merchant_id) do
    Phoenix.PubSub.unsubscribe(@pubsub, "merchant:#{merchant_id}:momo_transfers")
  end

  # ============================================================================
  # Private Implementation
  # ============================================================================

  defp sandbox_mode? do
    Application.get_env(:insurledger, :momo_sandbox, true)
  end

  defp execute_transfer(params) do
    with {:ok, token} <- get_disbursement_token(),
         {:ok, transaction} <- do_transfer(params, token) do
      # Start async polling for status
      spawn_status_poller(params.merchant_id, transaction, token)
      {:ok, transaction}
    end
  end

  defp get_disbursement_token do
    case MtnMomo.create_access_token(:disbursement) do
      {:ok, token} -> {:ok, token}
      {:error, reason} -> {:error, "Failed to authenticate: #{inspect(reason)}"}
    end
  end

  defp do_transfer(params, token) do
    transfer_params = %{
      amount: params.amount,
      payee_phone: params.phone,
      external_id: params.reference,
      payer_message: "Transfer from InsurLedger merchant",
      payee_note: "You received money from #{params.merchant_id}"
    }

    case MtnMomo.transfer(transfer_params, token) do
      {:ok, transaction} ->
        broadcast_transfer_update(params.merchant_id, {:transfer_initiated, transaction})
        {:ok, transaction}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp spawn_status_poller(merchant_id, transaction, token) do
    Task.start(fn ->
      poll_transfer_status(merchant_id, transaction, token, 0)
    end)
  end

  defp poll_transfer_status(merchant_id, transaction, token, attempt) when attempt < @max_poll_attempts do
    Process.sleep(@poll_interval)

    case MtnMomo.get_transfer_status(transaction.reference_id, token) do
      {:ok, updated_transaction} ->
        if Transaction.terminal?(updated_transaction) do
          broadcast_transfer_update(merchant_id, {:transfer_completed, updated_transaction})
        else
          poll_transfer_status(merchant_id, updated_transaction, token, attempt + 1)
        end

      {:error, reason} ->
        Logger.warning("[MomoTransferService] Failed to get status: #{inspect(reason)}")
        poll_transfer_status(merchant_id, transaction, token, attempt + 1)
    end
  end

  defp poll_transfer_status(merchant_id, transaction, _token, _attempt) do
    # Max attempts reached, mark as timeout
    Logger.error("[MomoTransferService] Transfer status polling timed out: #{transaction.reference_id}")
    timeout_transaction = %{transaction | status: :expired}
    broadcast_transfer_update(merchant_id, {:transfer_completed, timeout_transaction})
  end

  # ============================================================================
  # Sandbox Simulation
  # ============================================================================

  defp simulate_transfer(params) do
    reference_id = Ecto.UUID.generate()
    external_id = params.reference

    formatted_phone = MtnMomo.format_phone(params.phone)
    formatted_phone_with_plus = if String.starts_with?(formatted_phone, "+"), do: formatted_phone, else: "+#{formatted_phone}"

    transaction = %Transaction{
      reference_id: reference_id,
      external_id: external_id,
      type: :disbursement,
      status: :pending,
      amount: params.amount,
      currency: "GHS",
      payee_phone: formatted_phone_with_plus,
      created_at: DateTime.utc_now()
    }

    broadcast_transfer_update(params.merchant_id, {:transfer_initiated, transaction})

    # Simulate async completion
    spawn_sandbox_completion(params.merchant_id, transaction)

    {:ok, transaction}
  end

  defp spawn_sandbox_completion(merchant_id, transaction) do
    Task.start(fn ->
      # Simulate network delay (1-3 seconds)
      delay = Enum.random(1000..3000)
      Process.sleep(delay)

      # 95% success rate in sandbox
      completed_transaction =
        if :rand.uniform(100) <= 95 do
          %{transaction |
            status: :successful,
            financial_transaction_id: "SANDBOX-#{:rand.uniform(999_999)}",
            completed_at: DateTime.utc_now()
          }
        else
          %{transaction |
            status: :failed,
            failure_reason: "SANDBOX_SIMULATED_FAILURE",
            completed_at: DateTime.utc_now()
          }
        end

      broadcast_transfer_update(merchant_id, {:transfer_completed, completed_transaction})
    end)
  end

  # ============================================================================
  # PubSub Broadcasting
  # ============================================================================

  defp broadcast_transfer_update(merchant_id, message) do
    Phoenix.PubSub.broadcast(
      @pubsub,
      "merchant:#{merchant_id}:momo_transfers",
      message
    )
  end
end
