defmodule InsurLedger.WebhooksFixtures do
  @moduledoc """
  Test fixtures for the Webhooks context.

  Provides factory functions for creating webhook endpoints, deliveries,
  and related test data.
  """

  alias InsurLedger.Repo
  alias InsurLedger.Webhooks.{WebhookEndpoint, WebhookDelivery}

  @doc """
  Creates a webhook endpoint for a merchant.

  ## Options
    * `:merchant_id` - Required. The merchant UUID
    * `:url` - Override the webhook URL (default: https://example.com/webhooks)
    * `:events` - Override subscribed events (default: ["payment.completed"])
    * `:enabled` - Override enabled status (default: true)
    * `:secret` - Override the secret (default: auto-generated)

  ## Examples

      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id)
      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id, events: ["payment.failed"])
  """
  def webhook_endpoint_fixture(attrs \\ %{}) do
    default_attrs = %{
      url: "https://example.com/webhooks/#{System.unique_integer([:positive])}",
      events: ["payment.completed"],
      description: "Test webhook endpoint",
      enabled: true
    }

    merged_attrs = Map.merge(default_attrs, Map.new(attrs))

    {:ok, endpoint} =
      %WebhookEndpoint{}
      |> WebhookEndpoint.changeset(merged_attrs)
      |> Repo.insert()

    endpoint
  end

  @doc """
  Creates a webhook delivery for testing.

  ## Options
    * `:webhook_endpoint_id` - Required. The endpoint UUID
    * `:event_type` - Override event type (default: "payment.completed")
    * `:payload` - Override the payload
    * `:status` - Override status (default: "pending")

  ## Examples

      delivery = webhook_delivery_fixture(webhook_endpoint_id: endpoint.id)
  """
  def webhook_delivery_fixture(attrs \\ %{}) do
    attrs = Map.new(attrs)
    event_id = attrs[:event_id] || Ecto.UUID.generate()

    # Fields that go through the changeset
    changeset_attrs = %{
      webhook_endpoint_id: attrs[:webhook_endpoint_id],
      event_type: Map.get(attrs, :event_type, "payment.completed"),
      event_id: event_id,
      payload: Map.get(attrs, :payload, %{
        event: "payment.completed",
        payment: %{
          id: Ecto.UUID.generate(),
          reference: "PAY-#{System.unique_integer([:positive])}",
          amount: 10000,
          currency: "GHS",
          status: "completed"
        },
        merchant_id: Ecto.UUID.generate(),
        occurred_at: DateTime.utc_now() |> DateTime.to_iso8601()
      }),
      max_attempts: Map.get(attrs, :max_attempts, 5)
    }

    # Fields set directly (not in changeset cast)
    status = Map.get(attrs, :status, "pending")
    attempts = Map.get(attrs, :attempts, 0)
    next_retry_at = Map.get(attrs, :next_retry_at)

    {:ok, delivery} =
      %WebhookDelivery{}
      |> WebhookDelivery.changeset(changeset_attrs)
      |> Ecto.Changeset.put_change(:status, status)
      |> Ecto.Changeset.put_change(:attempts, attempts)
      |> then(fn changeset ->
        if next_retry_at do
          Ecto.Changeset.put_change(changeset, :next_retry_at, next_retry_at)
        else
          changeset
        end
      end)
      |> Repo.insert()

    delivery
  end

  @doc """
  Creates a webhook delivery with an associated endpoint.

  Convenience function that creates both the endpoint and delivery.
  """
  def webhook_delivery_with_endpoint_fixture(merchant_id, attrs \\ %{}) do
    endpoint_attrs = Map.get(attrs, :endpoint, %{})
    delivery_attrs = Map.get(attrs, :delivery, %{})

    endpoint = webhook_endpoint_fixture(Map.put(endpoint_attrs, :merchant_id, merchant_id))

    delivery =
      delivery_attrs
      |> Map.put(:webhook_endpoint_id, endpoint.id)
      |> webhook_delivery_fixture()

    delivery = %{delivery | webhook_endpoint: endpoint}

    {endpoint, delivery}
  end

  @doc """
  Returns valid webhook endpoint attributes for testing changesets.
  """
  def valid_webhook_endpoint_attributes(attrs \\ %{}) do
    Map.merge(
      %{
        url: "https://example.com/webhooks/#{System.unique_integer([:positive])}",
        events: ["payment.completed"],
        description: "Test endpoint",
        enabled: true
      },
      attrs
    )
  end

  @doc """
  Returns valid webhook delivery attributes for testing changesets.
  """
  def valid_webhook_delivery_attributes(attrs \\ %{}) do
    Map.merge(
      %{
        event_type: "payment.completed",
        event_id: Ecto.UUID.generate(),
        payload: %{event: "payment.completed", data: %{}},
        status: "pending"
      },
      attrs
    )
  end
end
