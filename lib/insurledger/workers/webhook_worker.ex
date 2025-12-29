defmodule InsurLedger.Workers.WebhookWorker do
  @moduledoc """
  Handles asynchronous webhook delivery to merchant endpoints.

  This worker is responsible for:
  - Making HTTP POST requests to merchant webhook URLs
  - Signing payloads with HMAC-SHA256 for verification
  - Handling responses and updating delivery status
  - Scheduling retries with exponential backoff on failure

  ## Delivery Flow

  1. Job receives `delivery_id`
  2. Fetch delivery with associated endpoint
  3. Build signed request (payload + headers)
  4. POST to endpoint URL with timeout
  5. Record response and update status
  6. On failure: schedule retry or mark as permanently failed

  ## Headers Sent

  - `Content-Type: application/json`
  - `X-InsurLedger-Signature: <hmac-sha256-hex>`
  - `X-InsurLedger-Timestamp: <unix-timestamp>`
  - `X-InsurLedger-Event: <event-type>`
  - `X-InsurLedger-Delivery-Id: <delivery-uuid>`

  ## Retry Strategy

  Exponential backoff with jitter:
  - Attempt 1: ~30 seconds
  - Attempt 2: ~2 minutes
  - Attempt 3: ~8 minutes
  - Attempt 4: ~30 minutes
  - Attempt 5: ~2 hours (final attempt)

  After 5 failed attempts, the delivery is marked as permanently failed
  and the endpoint's consecutive failure counter is incremented.
  """
  use Oban.Worker,
    queue: :webhooks,
    max_attempts: 1,  # We handle retries manually via scheduling
    priority: 1

  alias InsurLedger.Webhooks
  alias InsurLedger.Webhooks.{WebhookDelivery, WebhookEndpoint}

  require Logger

  @http_timeout_ms 30_000

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"delivery_id" => delivery_id}}) do
    Logger.info("[WebhookWorker] Processing delivery #{delivery_id}")

    case Webhooks.get_delivery(delivery_id) do
      nil ->
        Logger.error("[WebhookWorker] Delivery #{delivery_id} not found")
        {:discard, "Delivery not found"}

      %WebhookDelivery{} = delivery ->
        deliver_webhook(delivery)
    end
  end

  def perform(%Oban.Job{args: args}) do
    Logger.error("[WebhookWorker] Invalid job args: #{inspect(args)}")
    {:discard, "Invalid job arguments"}
  end

  @doc """
  Attempts to deliver a webhook to its endpoint.
  """
  def deliver_webhook(%WebhookDelivery{webhook_endpoint: endpoint} = delivery) do
    cond do
      is_nil(endpoint) ->
        Logger.error("[WebhookWorker] Endpoint not loaded for delivery #{delivery.id}")
        {:error, "Endpoint not loaded"}

      not endpoint.enabled ->
        Logger.warning("[WebhookWorker] Endpoint #{endpoint.id} is disabled, skipping delivery")
        mark_as_skipped(delivery, "Endpoint disabled")

      true ->
        execute_delivery(delivery, endpoint)
    end
  end

  defp execute_delivery(%WebhookDelivery{} = delivery, %WebhookEndpoint{} = endpoint) do
    payload = Jason.encode!(delivery.payload)
    timestamp = System.system_time(:second)
    signature = Webhooks.sign_payload(payload, endpoint.secret)

    headers = [
      {"Content-Type", "application/json"},
      {"X-InsurLedger-Signature", signature},
      {"X-InsurLedger-Timestamp", to_string(timestamp)},
      {"X-InsurLedger-Event", delivery.event_type},
      {"X-InsurLedger-Delivery-Id", delivery.id}
    ]

    Logger.info(
      "[WebhookWorker] Sending #{delivery.event_type} to #{endpoint.url} " <>
        "(attempt #{delivery.attempts + 1}/#{delivery.max_attempts})"
    )

    case make_request(endpoint.url, payload, headers) do
      {:ok, status, response_headers, body} when status >= 200 and status < 300 ->
        handle_success(delivery, status, response_headers, body)

      {:ok, status, response_headers, body} ->
        handle_failure(delivery, status, response_headers, body, nil)

      {:error, reason} ->
        handle_failure(delivery, nil, nil, nil, format_error(reason))
    end
  end

  defp make_request(url, body, headers) do
    # Use Req for HTTP requests (higher-level client included in the project)
    headers_map = Map.new(headers)

    case Req.post(url,
           body: body,
           headers: headers_map,
           receive_timeout: @http_timeout_ms,
           retry: false  # We handle retries ourselves
         ) do
      {:ok, %Req.Response{status: status, headers: resp_headers, body: resp_body}} ->
        {:ok, status, Map.new(resp_headers), resp_body}

      {:error, %Req.TransportError{reason: reason}} ->
        {:error, {:transport_error, reason}}

      {:error, exception} ->
        {:error, {:exception, Exception.message(exception)}}
    end
  rescue
    exception ->
      Logger.error("[WebhookWorker] Request exception: #{inspect(exception)}")
      {:error, {:exception, Exception.message(exception)}}
  end

  defp handle_success(delivery, status, headers, body) do
    Logger.info("[WebhookWorker] Delivery #{delivery.id} succeeded with status #{status}")

    response_attrs = %{
      status: status,
      headers: headers,
      body: body
    }

    case Webhooks.mark_delivered(delivery, response_attrs) do
      {:ok, _updated_delivery} ->
        :ok

      {:error, reason} ->
        Logger.error("[WebhookWorker] Failed to mark delivery as delivered: #{inspect(reason)}")
        {:error, reason}
    end
  end

  defp handle_failure(delivery, status, headers, body, error_message) do
    Logger.warning(
      "[WebhookWorker] Delivery #{delivery.id} failed " <>
        "(status: #{inspect(status)}, error: #{inspect(error_message)})"
    )

    response_attrs = %{
      status: status,
      headers: headers,
      body: body,
      error: error_message
    }

    case Webhooks.mark_failed(delivery, response_attrs) do
      {:ok, %{status: "retrying"} = updated_delivery} ->
        schedule_retry(updated_delivery)

      {:ok, %{status: "failed"}} ->
        Logger.error("[WebhookWorker] Delivery #{delivery.id} permanently failed after max attempts")
        :ok

      {:error, reason} ->
        Logger.error("[WebhookWorker] Failed to mark delivery as failed: #{inspect(reason)}")
        {:error, reason}
    end
  end

  defp schedule_retry(%WebhookDelivery{id: id, next_retry_at: next_retry_at} = delivery) do
    delay_seconds =
      if next_retry_at do
        max(0, DateTime.diff(next_retry_at, DateTime.utc_now(), :second))
      else
        # Fallback: use exponential backoff calculation
        WebhookDelivery.calculate_next_retry(delivery.attempts)
        |> DateTime.diff(DateTime.utc_now(), :second)
        |> max(0)
      end

    Logger.info(
      "[WebhookWorker] Scheduling retry for delivery #{id} in #{delay_seconds} seconds"
    )

    %{delivery_id: id}
    |> __MODULE__.new(schedule_in: delay_seconds)
    |> Oban.insert()

    :ok
  end

  defp mark_as_skipped(delivery, reason) do
    # Mark as failed without counting against retry limit
    delivery
    |> Ecto.Changeset.change(%{
      status: "failed",
      error_message: reason,
      completed_at: DateTime.utc_now()
    })
    |> InsurLedger.Repo.update()

    :ok
  end

  defp format_error({:transport_error, :timeout}), do: "Connection timed out"
  defp format_error({:transport_error, :closed}), do: "Connection closed"
  defp format_error({:transport_error, :econnrefused}), do: "Connection refused"
  defp format_error({:transport_error, reason}), do: "Transport error: #{inspect(reason)}"
  defp format_error({:exception, message}), do: "Exception: #{message}"
  defp format_error(reason), do: "Error: #{inspect(reason)}"

  @doc """
  Convenience function to enqueue a webhook delivery job.

  ## Examples

      WebhookWorker.enqueue(delivery)
      WebhookWorker.enqueue(delivery, schedule_in: 60)
  """
  def enqueue(%WebhookDelivery{id: id}, opts \\ []) do
    %{delivery_id: id}
    |> __MODULE__.new(opts)
    |> Oban.insert()
  end

  @doc """
  Requeues all pending retries that are due.

  This is typically called by a cron job to catch any retries that
  may have been missed (e.g., after a server restart).
  """
  def requeue_pending_retries do
    Logger.info("[WebhookWorker] Requeuing pending retries...")

    deliveries = Webhooks.get_pending_retries(100)
    count = length(deliveries)

    Enum.each(deliveries, fn delivery ->
      enqueue(delivery)
    end)

    Logger.info("[WebhookWorker] Requeued #{count} pending retries")
    {:ok, count}
  end
end
