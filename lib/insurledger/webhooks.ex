defmodule InsurLedger.Webhooks do
  @moduledoc """
  Context for managing webhook endpoints and deliveries.

  Provides functionality for:
  - Merchant webhook endpoint configuration
  - Webhook payload generation and signing
  - Delivery tracking and retry management
  - Event dispatching to subscribed endpoints

  ## Usage

      # Register a webhook endpoint for a merchant
      {:ok, endpoint} = Webhooks.create_endpoint(merchant_id, %{
        url: "https://merchant.com/webhooks",
        events: ["payment.completed", "payment.failed"]
      })

      # Dispatch an event (typically called internally)
      :ok = Webhooks.dispatch_event("payment.completed", payment_id, payload)

  ## Signature Verification

  Merchants should verify webhook signatures using HMAC-SHA256:

      signature = headers["x-insurledger-signature"]
      expected = :crypto.mac(:hmac, :sha256, secret, body) |> Base.encode16(case: :lower)
      if Plug.Crypto.secure_compare(signature, expected), do: :ok, else: :error
  """

  import Ecto.Query, warn: false
  alias InsurLedger.Repo
  alias InsurLedger.Webhooks.{WebhookEndpoint, WebhookDelivery}
  alias InsurLedger.Workers.WebhookWorker

  # ============================================================================
  # Endpoint Management
  # ============================================================================

  @doc """
  Creates a new webhook endpoint for a merchant.

  ## Options

  - `:url` - Required. The HTTPS URL to send webhooks to.
  - `:events` - Required. List of event types to subscribe to.
  - `:description` - Optional. Human-readable description.

  Returns the endpoint with an auto-generated secret for signature verification.
  """
  def create_endpoint(merchant_id, attrs) do
    attrs = Map.put(attrs, :merchant_id, merchant_id)

    %WebhookEndpoint{}
    |> WebhookEndpoint.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Updates an existing webhook endpoint.
  """
  def update_endpoint(%WebhookEndpoint{} = endpoint, attrs) do
    endpoint
    |> WebhookEndpoint.update_changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Deletes a webhook endpoint and all its delivery history.
  """
  def delete_endpoint(%WebhookEndpoint{} = endpoint) do
    Repo.delete(endpoint)
  end

  @doc """
  Gets a webhook endpoint by ID.
  """
  def get_endpoint(id) do
    Repo.get(WebhookEndpoint, id)
  end

  @doc """
  Gets a webhook endpoint by ID, ensuring it belongs to the merchant.
  """
  def get_endpoint(id, merchant_id) do
    WebhookEndpoint
    |> where([e], e.id == ^id and e.merchant_id == ^merchant_id)
    |> Repo.one()
  end

  @doc """
  Lists all webhook endpoints for a merchant.
  """
  def list_endpoints(merchant_id, opts \\ []) do
    enabled_only = Keyword.get(opts, :enabled_only, false)

    WebhookEndpoint
    |> where([e], e.merchant_id == ^merchant_id)
    |> then(fn q -> if enabled_only, do: where(q, [e], e.enabled == true), else: q end)
    |> order_by(desc: :inserted_at)
    |> Repo.all()
  end

  @doc """
  Re-enables a disabled webhook endpoint.
  """
  def enable_endpoint(%WebhookEndpoint{} = endpoint) do
    endpoint
    |> WebhookEndpoint.enable_changeset()
    |> Repo.update()
  end

  @doc """
  Regenerates the secret for a webhook endpoint.
  Returns the new secret (only time it's visible in plaintext).
  """
  def regenerate_secret(%WebhookEndpoint{} = endpoint) do
    new_secret = :crypto.strong_rand_bytes(32) |> Base.url_encode64(padding: false)

    case endpoint
         |> Ecto.Changeset.change(%{secret: new_secret})
         |> Repo.update() do
      {:ok, updated} -> {:ok, updated, new_secret}
      error -> error
    end
  end

  # ============================================================================
  # Event Dispatching
  # ============================================================================

  @doc """
  Dispatches an event to all subscribed webhook endpoints.

  This creates WebhookDelivery records and enqueues Oban jobs
  for async delivery. Does not block the caller.

  ## Parameters

  - `event_type` - The event type (e.g., "payment.completed")
  - `merchant_id` - The merchant to dispatch to
  - `event_id` - Unique identifier for this event (for idempotency)
  - `payload` - The event payload (will be JSON-encoded)

  ## Returns

  - `{:ok, count}` - Number of deliveries enqueued
  - `{:error, reason}` - If something went wrong
  """
  def dispatch_event(event_type, merchant_id, event_id, payload) do
    # Find all enabled endpoints subscribed to this event
    endpoints =
      WebhookEndpoint
      |> where([e], e.merchant_id == ^merchant_id)
      |> where([e], e.enabled == true)
      |> where([e], ^event_type in e.events)
      |> Repo.all()

    # Create deliveries and enqueue jobs
    deliveries =
      Enum.map(endpoints, fn endpoint ->
        case create_delivery(endpoint, event_type, event_id, payload) do
          {:ok, delivery} ->
            # Enqueue the webhook job
            %{delivery_id: delivery.id}
            |> WebhookWorker.new()
            |> Oban.insert()

            {:ok, delivery}

          error ->
            error
        end
      end)

    successful = Enum.count(deliveries, &match?({:ok, _}, &1))
    {:ok, successful}
  end

  @doc """
  Creates a webhook delivery record.
  """
  def create_delivery(%WebhookEndpoint{} = endpoint, event_type, event_id, payload) do
    %WebhookDelivery{}
    |> WebhookDelivery.changeset(%{
      webhook_endpoint_id: endpoint.id,
      event_type: event_type,
      event_id: event_id,
      payload: payload
    })
    |> Repo.insert()
  end

  # ============================================================================
  # Delivery Management
  # ============================================================================

  @doc """
  Gets a delivery by ID with its endpoint preloaded.
  """
  def get_delivery(id) do
    WebhookDelivery
    |> Repo.get(id)
    |> Repo.preload(:webhook_endpoint)
  end

  @doc """
  Lists recent deliveries for an endpoint.
  """
  def list_deliveries(endpoint_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 50)
    status = Keyword.get(opts, :status)

    WebhookDelivery
    |> where([d], d.webhook_endpoint_id == ^endpoint_id)
    |> then(fn q -> if status, do: where(q, [d], d.status == ^status), else: q end)
    |> order_by(desc: :inserted_at)
    |> limit(^limit)
    |> Repo.all()
  end

  @doc """
  Gets deliveries that are due for retry.
  """
  def get_pending_retries(limit \\ 100) do
    now = DateTime.utc_now()

    WebhookDelivery
    |> where([d], d.status == "retrying")
    |> where([d], d.next_retry_at <= ^now)
    |> limit(^limit)
    |> Repo.all()
    |> Repo.preload(:webhook_endpoint)
  end

  @doc """
  Marks a delivery as successfully delivered.
  Also updates the endpoint's success tracking.
  """
  def mark_delivered(%WebhookDelivery{} = delivery, response_attrs) do
    Repo.transaction(fn ->
      # Update delivery
      {:ok, updated_delivery} =
        delivery
        |> WebhookDelivery.attempt_changeset(response_attrs)
        |> Repo.update()

      # Update endpoint success tracking
      endpoint = Repo.get!(WebhookEndpoint, delivery.webhook_endpoint_id)

      {:ok, _} =
        endpoint
        |> WebhookEndpoint.success_changeset()
        |> Repo.update()

      updated_delivery
    end)
  end

  @doc """
  Marks a delivery attempt as failed and schedules retry if applicable.
  Also updates the endpoint's failure tracking.
  """
  def mark_failed(%WebhookDelivery{} = delivery, response_attrs) do
    Repo.transaction(fn ->
      # Update delivery
      {:ok, updated_delivery} =
        delivery
        |> WebhookDelivery.attempt_changeset(response_attrs)
        |> Repo.update()

      # Update endpoint failure tracking
      endpoint = Repo.get!(WebhookEndpoint, delivery.webhook_endpoint_id)

      {:ok, _} =
        endpoint
        |> WebhookEndpoint.failure_changeset()
        |> Repo.update()

      updated_delivery
    end)
  end

  # ============================================================================
  # Payload Signing
  # ============================================================================

  @doc """
  Signs a webhook payload using HMAC-SHA256.

  The signature should be included in the `X-InsurLedger-Signature` header.
  Merchants verify by computing the same signature using their secret.
  """
  def sign_payload(payload, secret) when is_binary(payload) and is_binary(secret) do
    :crypto.mac(:hmac, :sha256, secret, payload)
    |> Base.encode16(case: :lower)
  end

  def sign_payload(payload, secret) when is_map(payload) do
    payload
    |> Jason.encode!()
    |> sign_payload(secret)
  end

  @doc """
  Verifies a webhook signature.
  """
  def verify_signature(payload, signature, secret) do
    expected = sign_payload(payload, secret)
    Plug.Crypto.secure_compare(expected, signature)
  end

  @doc """
  Builds the complete webhook payload with metadata.
  """
  def build_payload(event_type, event_id, data) do
    %{
      id: Ecto.UUID.generate(),
      type: event_type,
      event_id: event_id,
      created_at: DateTime.utc_now() |> DateTime.to_iso8601(),
      data: data
    }
  end

  # ============================================================================
  # Statistics
  # ============================================================================

  @doc """
  Gets delivery statistics for an endpoint.
  """
  def get_endpoint_stats(endpoint_id) do
    stats =
      WebhookDelivery
      |> where([d], d.webhook_endpoint_id == ^endpoint_id)
      |> group_by([d], d.status)
      |> select([d], {d.status, count(d.id)})
      |> Repo.all()
      |> Map.new()

    %{
      total: Enum.sum(Map.values(stats)),
      pending: Map.get(stats, "pending", 0),
      delivered: Map.get(stats, "delivered", 0),
      retrying: Map.get(stats, "retrying", 0),
      failed: Map.get(stats, "failed", 0)
    }
  end
end
