defmodule InsurLedger.WebhooksTest do
  use InsurLedger.DataCase, async: true

  alias InsurLedger.Webhooks
  alias InsurLedger.Webhooks.{WebhookEndpoint, WebhookDelivery}

  import InsurLedger.MerchantsFixtures
  import InsurLedger.WebhooksFixtures

  describe "create_endpoint/2" do
    test "creates endpoint with valid attrs" do
      merchant = merchant_fixture()

      attrs = %{
        url: "https://example.com/webhooks",
        events: ["payment.completed", "payment.failed"],
        description: "My webhook"
      }

      assert {:ok, endpoint} = Webhooks.create_endpoint(merchant.id, attrs)
      assert endpoint.merchant_id == merchant.id
      assert endpoint.url == "https://example.com/webhooks"
      assert endpoint.events == ["payment.completed", "payment.failed"]
      assert endpoint.enabled == true
      assert is_binary(endpoint.secret)
    end

    test "returns error with invalid URL" do
      merchant = merchant_fixture()

      attrs = %{
        url: "not-a-valid-url",
        events: ["payment.completed"]
      }

      assert {:error, changeset} = Webhooks.create_endpoint(merchant.id, attrs)
      assert "must be a valid HTTP(S) URL" in errors_on(changeset).url
    end

    test "returns error with invalid event types" do
      merchant = merchant_fixture()

      attrs = %{
        url: "https://example.com/webhooks",
        events: ["invalid.event"]
      }

      assert {:error, changeset} = Webhooks.create_endpoint(merchant.id, attrs)
      assert errors_on(changeset).events != []
    end
  end

  describe "update_endpoint/2" do
    test "updates endpoint with valid attrs" do
      merchant = merchant_fixture()
      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id)

      attrs = %{
        url: "https://new-url.example.com/webhooks",
        events: ["payment.completed", "terminal.created"]
      }

      assert {:ok, updated} = Webhooks.update_endpoint(endpoint, attrs)
      assert updated.url == "https://new-url.example.com/webhooks"
      assert "terminal.created" in updated.events
    end

    test "can disable endpoint" do
      merchant = merchant_fixture()
      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id)

      assert {:ok, updated} = Webhooks.update_endpoint(endpoint, %{enabled: false})
      assert updated.enabled == false
    end
  end

  describe "delete_endpoint/1" do
    test "deletes the endpoint" do
      merchant = merchant_fixture()
      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id)

      assert {:ok, _deleted} = Webhooks.delete_endpoint(endpoint)
      assert Webhooks.get_endpoint(endpoint.id) == nil
    end
  end

  describe "get_endpoint/1" do
    test "returns endpoint by ID" do
      merchant = merchant_fixture()
      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id)

      assert found = Webhooks.get_endpoint(endpoint.id)
      assert found.id == endpoint.id
    end

    test "returns nil for non-existent ID" do
      assert Webhooks.get_endpoint(Ecto.UUID.generate()) == nil
    end
  end

  describe "get_endpoint/2" do
    test "returns endpoint for matching merchant" do
      merchant = merchant_fixture()
      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id)

      assert found = Webhooks.get_endpoint(endpoint.id, merchant.id)
      assert found.id == endpoint.id
    end

    test "returns nil for wrong merchant" do
      merchant1 = merchant_fixture()
      merchant2 = merchant_fixture()
      endpoint = webhook_endpoint_fixture(merchant_id: merchant1.id)

      assert Webhooks.get_endpoint(endpoint.id, merchant2.id) == nil
    end
  end

  describe "list_endpoints/2" do
    test "lists all endpoints for merchant" do
      merchant = merchant_fixture()
      endpoint1 = webhook_endpoint_fixture(merchant_id: merchant.id)
      endpoint2 = webhook_endpoint_fixture(merchant_id: merchant.id)

      endpoints = Webhooks.list_endpoints(merchant.id)

      assert length(endpoints) == 2
      ids = Enum.map(endpoints, & &1.id)
      assert endpoint1.id in ids
      assert endpoint2.id in ids
    end

    test "filters to enabled only when requested" do
      merchant = merchant_fixture()
      _enabled = webhook_endpoint_fixture(merchant_id: merchant.id, enabled: true)
      disabled = webhook_endpoint_fixture(merchant_id: merchant.id, enabled: false)

      # Update the disabled one to actually be disabled
      {:ok, _} = Webhooks.update_endpoint(disabled, %{enabled: false})

      endpoints = Webhooks.list_endpoints(merchant.id, enabled_only: true)

      assert length(endpoints) == 1
      assert hd(endpoints).enabled == true
    end

    test "returns empty list for merchant with no endpoints" do
      merchant = merchant_fixture()

      assert Webhooks.list_endpoints(merchant.id) == []
    end
  end

  describe "enable_endpoint/1" do
    test "re-enables a disabled endpoint" do
      merchant = merchant_fixture()
      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id)

      # Disable it first
      {:ok, disabled} = Webhooks.update_endpoint(endpoint, %{enabled: false})
      assert disabled.enabled == false

      # Re-enable
      {:ok, enabled} = Webhooks.enable_endpoint(disabled)
      assert enabled.enabled == true
      assert enabled.consecutive_failures == 0
    end
  end

  describe "regenerate_secret/1" do
    test "generates new secret" do
      merchant = merchant_fixture()
      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id)
      old_secret = endpoint.secret

      assert {:ok, updated, new_secret} = Webhooks.regenerate_secret(endpoint)
      assert updated.secret != old_secret
      assert updated.secret == new_secret
      assert byte_size(new_secret) >= 32
    end
  end

  describe "dispatch_event/4" do
    test "creates deliveries for subscribed endpoints" do
      merchant = merchant_fixture()

      _endpoint = webhook_endpoint_fixture(
        merchant_id: merchant.id,
        events: ["payment.completed"]
      )

      payload = %{amount: 10000, reference: "PAY-123"}
      event_id = Ecto.UUID.generate()

      assert {:ok, 1} = Webhooks.dispatch_event("payment.completed", merchant.id, event_id, payload)
    end

    test "only dispatches to enabled endpoints subscribed to event" do
      merchant = merchant_fixture()

      # Subscribed and enabled
      _ep1 = webhook_endpoint_fixture(
        merchant_id: merchant.id,
        events: ["payment.completed"],
        enabled: true
      )

      # Subscribed but will be disabled
      ep2 = webhook_endpoint_fixture(
        merchant_id: merchant.id,
        events: ["payment.completed"]
      )
      {:ok, _} = Webhooks.update_endpoint(ep2, %{enabled: false})

      # Enabled but not subscribed to this event
      _ep3 = webhook_endpoint_fixture(
        merchant_id: merchant.id,
        events: ["payment.failed"],
        enabled: true
      )

      payload = %{amount: 5000}
      event_id = Ecto.UUID.generate()

      # Should only dispatch to ep1
      assert {:ok, 1} = Webhooks.dispatch_event("payment.completed", merchant.id, event_id, payload)
    end

    test "returns 0 when no endpoints match" do
      merchant = merchant_fixture()
      event_id = Ecto.UUID.generate()

      assert {:ok, 0} = Webhooks.dispatch_event("payment.completed", merchant.id, event_id, %{})
    end
  end

  describe "create_delivery/4" do
    test "creates delivery record" do
      merchant = merchant_fixture()
      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id)
      event_id = Ecto.UUID.generate()
      payload = %{key: "value"}

      assert {:ok, delivery} = Webhooks.create_delivery(endpoint, "payment.completed", event_id, payload)
      assert delivery.webhook_endpoint_id == endpoint.id
      assert delivery.event_type == "payment.completed"
      assert delivery.event_id == event_id
      assert delivery.payload == payload
      assert delivery.status == "pending"
    end
  end

  describe "get_delivery/1" do
    test "returns delivery with endpoint preloaded" do
      merchant = merchant_fixture()
      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id)
      delivery = webhook_delivery_fixture(webhook_endpoint_id: endpoint.id)

      found = Webhooks.get_delivery(delivery.id)

      assert found.id == delivery.id
      assert found.webhook_endpoint.id == endpoint.id
    end

    test "returns nil for non-existent delivery" do
      assert Webhooks.get_delivery(Ecto.UUID.generate()) == nil
    end
  end

  describe "list_deliveries/2" do
    test "lists deliveries for endpoint" do
      merchant = merchant_fixture()
      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id)
      delivery1 = webhook_delivery_fixture(webhook_endpoint_id: endpoint.id)
      delivery2 = webhook_delivery_fixture(webhook_endpoint_id: endpoint.id)

      deliveries = Webhooks.list_deliveries(endpoint.id)

      assert length(deliveries) == 2
      ids = Enum.map(deliveries, & &1.id)
      assert delivery1.id in ids
      assert delivery2.id in ids
    end

    test "filters by status" do
      merchant = merchant_fixture()
      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id)
      _pending = webhook_delivery_fixture(webhook_endpoint_id: endpoint.id, status: "pending")
      _delivered = webhook_delivery_fixture(webhook_endpoint_id: endpoint.id, status: "delivered")

      deliveries = Webhooks.list_deliveries(endpoint.id, status: "pending")

      assert length(deliveries) == 1
      assert hd(deliveries).status == "pending"
    end

    test "respects limit option" do
      merchant = merchant_fixture()
      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id)

      for _ <- 1..5 do
        webhook_delivery_fixture(webhook_endpoint_id: endpoint.id)
      end

      deliveries = Webhooks.list_deliveries(endpoint.id, limit: 3)

      assert length(deliveries) == 3
    end
  end

  describe "mark_delivered/2" do
    test "updates delivery and endpoint success tracking" do
      merchant = merchant_fixture()
      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id)
      delivery = webhook_delivery_fixture(webhook_endpoint_id: endpoint.id)

      response = %{status: 200, body: "OK", headers: %{}}

      assert {:ok, updated} = Webhooks.mark_delivered(delivery, response)
      assert updated.status == "delivered"
      assert updated.response_status == 200

      # Verify endpoint was updated
      endpoint = Webhooks.get_endpoint(endpoint.id)
      assert endpoint.last_success_at != nil
      assert endpoint.consecutive_failures == 0
    end
  end

  describe "mark_failed/2" do
    test "updates delivery and endpoint failure tracking" do
      merchant = merchant_fixture()
      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id)
      delivery = webhook_delivery_fixture(webhook_endpoint_id: endpoint.id)

      response = %{status: 500, body: "Error", headers: %{}}

      assert {:ok, updated} = Webhooks.mark_failed(delivery, response)
      assert updated.status == "retrying"
      assert updated.response_status == 500

      # Verify endpoint failure tracking was updated
      endpoint = Webhooks.get_endpoint(endpoint.id)
      assert endpoint.last_failure_at != nil
      assert endpoint.consecutive_failures == 1
    end
  end

  describe "sign_payload/2" do
    test "signs payload with HMAC-SHA256" do
      payload = ~s({"event":"payment.completed"})
      secret = "test_secret_key"

      signature = Webhooks.sign_payload(payload, secret)

      # Signature should be 64 hex characters (256 bits = 32 bytes = 64 hex chars)
      assert byte_size(signature) == 64
      assert Regex.match?(~r/^[a-f0-9]+$/, signature)
    end

    test "produces consistent signatures for same input" do
      payload = ~s({"id":"123"})
      secret = "secret"

      sig1 = Webhooks.sign_payload(payload, secret)
      sig2 = Webhooks.sign_payload(payload, secret)

      assert sig1 == sig2
    end

    test "produces different signatures for different payloads" do
      secret = "secret"

      sig1 = Webhooks.sign_payload("payload1", secret)
      sig2 = Webhooks.sign_payload("payload2", secret)

      assert sig1 != sig2
    end

    test "accepts map payload and encodes to JSON" do
      payload = %{event: "test", amount: 100}
      secret = "secret"

      signature = Webhooks.sign_payload(payload, secret)

      # Should produce same result as signing the JSON string
      json = Jason.encode!(payload)
      expected = Webhooks.sign_payload(json, secret)

      assert signature == expected
    end
  end

  describe "verify_signature/3" do
    test "returns true for valid signature" do
      payload = ~s({"amount":100})
      secret = "secret_key"
      signature = Webhooks.sign_payload(payload, secret)

      assert Webhooks.verify_signature(payload, signature, secret) == true
    end

    test "returns false for invalid signature" do
      payload = ~s({"amount":100})
      secret = "secret_key"

      assert Webhooks.verify_signature(payload, "invalid_signature", secret) == false
    end

    test "returns false for tampered payload" do
      payload = ~s({"amount":100})
      secret = "secret_key"
      signature = Webhooks.sign_payload(payload, secret)

      tampered = ~s({"amount":200})

      assert Webhooks.verify_signature(tampered, signature, secret) == false
    end
  end

  describe "build_payload/3" do
    test "builds complete webhook payload with metadata" do
      event_type = "payment.completed"
      event_id = Ecto.UUID.generate()
      data = %{amount: 10000, currency: "GHS"}

      payload = Webhooks.build_payload(event_type, event_id, data)

      assert is_binary(payload.id)
      assert payload.type == "payment.completed"
      assert payload.event_id == event_id
      assert is_binary(payload.created_at)
      assert payload.data == data
    end
  end

  describe "get_endpoint_stats/1" do
    test "returns delivery statistics" do
      merchant = merchant_fixture()
      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id)

      # Create deliveries with different statuses
      webhook_delivery_fixture(webhook_endpoint_id: endpoint.id, status: "pending")
      webhook_delivery_fixture(webhook_endpoint_id: endpoint.id, status: "pending")
      webhook_delivery_fixture(webhook_endpoint_id: endpoint.id, status: "delivered")
      webhook_delivery_fixture(webhook_endpoint_id: endpoint.id, status: "failed")

      stats = Webhooks.get_endpoint_stats(endpoint.id)

      assert stats.total == 4
      assert stats.pending == 2
      assert stats.delivered == 1
      assert stats.failed == 1
      assert stats.retrying == 0
    end

    test "returns zeros for endpoint with no deliveries" do
      merchant = merchant_fixture()
      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id)

      stats = Webhooks.get_endpoint_stats(endpoint.id)

      assert stats.total == 0
      assert stats.pending == 0
      assert stats.delivered == 0
      assert stats.failed == 0
      assert stats.retrying == 0
    end
  end
end
