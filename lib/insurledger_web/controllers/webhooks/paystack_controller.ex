defmodule InsurLedgerWeb.Webhooks.PaystackController do
  @moduledoc """
  Handles Paystack webhook events for payment processing.

  Paystack sends webhooks for various events including:
  - charge.success: Payment completed successfully
  - charge.failed: Payment failed
  - transfer.success: Transfer to subaccount completed
  - transfer.failed: Transfer to subaccount failed

  Security:
  - All webhooks are verified using HMAC SHA512 signature
  - Signature is computed from raw request body using secret key
  - Invalid signatures are rejected with 401

  Idempotency:
  - Duplicate webhooks are handled gracefully
  - Already-processed payments return 200 OK
  - Transaction IDs are stored to detect duplicates
  """

  use InsurLedgerWeb, :controller

  alias InsurLedger.Adapters.Paystack
  alias InsurLedger.Insurance.PolicyPayments
  alias InsurLedger.Workers.CommissionDistributionWorker

  require Logger

  @doc """
  Handles incoming Paystack webhook events.

  Verifies the webhook signature, parses the event, and routes
  to the appropriate handler based on event type.

  Always returns 200 OK after successful signature verification
  to prevent Paystack from retrying.
  """
  def handle(conn, _params) do
    with {:ok, raw_body} <- get_raw_body(conn),
         {:ok, signature} <- get_signature(conn),
         :ok <- verify_signature(raw_body, signature),
         {:ok, event} <- Paystack.parse_webhook_event(raw_body) do
      # Process the event asynchronously in production
      # For now, process synchronously for simpler error handling
      result = process_event(event)
      log_event_result(event, result)

      # Always return 200 to acknowledge receipt
      conn
      |> put_status(:ok)
      |> json(%{success: true, message: "Webhook received"})
    else
      {:error, :missing_body} ->
        Logger.warning("Paystack webhook: Missing request body")

        conn
        |> put_status(:bad_request)
        |> json(%{success: false, error: "Missing request body"})

      {:error, :missing_signature} ->
        Logger.warning("Paystack webhook: Missing signature header")

        conn
        |> put_status(:unauthorized)
        |> json(%{success: false, error: "Missing signature"})

      {:error, :invalid_signature} ->
        Logger.warning("Paystack webhook: Invalid signature")

        conn
        |> put_status(:unauthorized)
        |> json(%{success: false, error: "Invalid signature"})

      {:error, :invalid_json} ->
        Logger.warning("Paystack webhook: Invalid JSON payload")

        conn
        |> put_status(:bad_request)
        |> json(%{success: false, error: "Invalid JSON"})

      {:error, reason} ->
        Logger.error("Paystack webhook: Unexpected error - #{inspect(reason)}")

        conn
        |> put_status(:internal_server_error)
        |> json(%{success: false, error: "Internal error"})
    end
  end

  # ============================================================================
  # Event Processing
  # ============================================================================

  defp process_event(%{event: :charge_success, data: data}) do
    reference = data[:reference]
    Logger.info("Processing charge.success for reference: #{reference}")

    case PolicyPayments.get_payment_by_reference(reference) do
      {:ok, payment} ->
        case PolicyPayments.process_payment_success(payment, data) do
          {:ok, updated_payment} ->
            # Trigger commission distribution asynchronously
            schedule_commission_distribution(updated_payment.id)
            {:ok, :processed}

          {:error, changeset} ->
            Logger.error("Failed to process payment success: #{inspect(changeset.errors)}")
            {:error, :update_failed}
        end

      {:error, :not_found} ->
        Logger.warning("Payment not found for reference: #{reference}")
        {:error, :payment_not_found}

      {:error, :already_processed} ->
        Logger.info("Payment already processed: #{reference}")
        {:ok, :already_processed}
    end
  end

  defp process_event(%{event: :charge_failed, data: data}) do
    reference = data[:reference]
    reason = data[:gateway_response] || "Payment failed"
    Logger.info("Processing charge.failed for reference: #{reference}")

    case PolicyPayments.get_payment_by_reference(reference) do
      {:ok, payment} ->
        case PolicyPayments.process_payment_failure(payment, reason, data) do
          {:ok, _updated_payment} ->
            {:ok, :processed}

          {:error, changeset} ->
            Logger.error("Failed to process payment failure: #{inspect(changeset.errors)}")
            {:error, :update_failed}
        end

      {:error, :not_found} ->
        Logger.warning("Payment not found for reference: #{reference}")
        {:error, :payment_not_found}

      {:error, :already_processed} ->
        Logger.info("Payment already processed: #{reference}")
        {:ok, :already_processed}
    end
  end

  defp process_event(%{event: :transfer_success, data: data}) do
    Logger.info("Transfer success: #{inspect(data[:reference])}")
    # Handle transfer success (for commission payouts)
    # This will be implemented when we add the settlement system
    {:ok, :acknowledged}
  end

  defp process_event(%{event: :transfer_failed, data: data}) do
    Logger.warning("Transfer failed: #{inspect(data[:reference])}")
    # Handle transfer failure (for commission payouts)
    # This will be implemented when we add the settlement system
    {:ok, :acknowledged}
  end

  defp process_event(%{event: event_type}) do
    Logger.debug("Ignoring unhandled event type: #{event_type}")
    {:ok, :ignored}
  end

  # ============================================================================
  # Helper Functions
  # ============================================================================

  defp get_raw_body(conn) do
    case conn.assigns[:raw_body] do
      nil -> {:error, :missing_body}
      "" -> {:error, :missing_body}
      body -> {:ok, body}
    end
  end

  defp get_signature(conn) do
    case get_req_header(conn, "x-paystack-signature") do
      [signature | _] when byte_size(signature) > 0 ->
        {:ok, signature}

      _ ->
        {:error, :missing_signature}
    end
  end

  defp verify_signature(raw_body, signature) do
    if Paystack.verify_webhook_signature(raw_body, signature) do
      :ok
    else
      {:error, :invalid_signature}
    end
  end

  defp schedule_commission_distribution(payment_id) do
    Logger.info("Scheduling commission distribution for payment: #{payment_id}")

    case CommissionDistributionWorker.enqueue(payment_id) do
      {:ok, _job} ->
        Logger.info("Commission distribution job enqueued for payment: #{payment_id}")
        :ok

      {:error, reason} ->
        Logger.error("Failed to enqueue commission distribution job: #{inspect(reason)}")
        # Don't fail the webhook - commission can be retried later
        :ok
    end
  end

  defp log_event_result(event, result) do
    case result do
      {:ok, status} ->
        Logger.info("Webhook #{event.event} processed: #{status}")

      {:error, reason} ->
        Logger.error("Webhook #{event.event} failed: #{reason}")
    end
  end
end
