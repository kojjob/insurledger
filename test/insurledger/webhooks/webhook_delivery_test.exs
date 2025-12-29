defmodule InsurLedger.Webhooks.WebhookDeliveryTest do
  use InsurLedger.DataCase, async: true

  alias InsurLedger.Webhooks.WebhookDelivery

  import InsurLedger.MerchantsFixtures
  import InsurLedger.WebhooksFixtures

  describe "changeset/2" do
    setup do
      merchant = merchant_fixture()
      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id)
      {:ok, endpoint: endpoint}
    end

    test "creates valid changeset with required fields", %{endpoint: endpoint} do
      attrs = %{
        webhook_endpoint_id: endpoint.id,
        event_type: "payment.completed",
        event_id: Ecto.UUID.generate(),
        payload: %{amount: 10000, currency: "GHS"}
      }

      changeset = WebhookDelivery.changeset(%WebhookDelivery{}, attrs)

      assert changeset.valid?
      assert get_field(changeset, :status) == "pending"
      assert get_field(changeset, :attempts) == 0
      assert get_field(changeset, :max_attempts) == 5
    end

    test "validates required fields" do
      changeset = WebhookDelivery.changeset(%WebhookDelivery{}, %{})

      refute changeset.valid?
      assert "can't be blank" in errors_on(changeset).webhook_endpoint_id
      assert "can't be blank" in errors_on(changeset).event_type
      assert "can't be blank" in errors_on(changeset).event_id
      assert "can't be blank" in errors_on(changeset).payload
    end

    test "allows custom max_attempts", %{endpoint: endpoint} do
      attrs = %{
        webhook_endpoint_id: endpoint.id,
        event_type: "payment.completed",
        event_id: Ecto.UUID.generate(),
        payload: %{},
        max_attempts: 10
      }

      changeset = WebhookDelivery.changeset(%WebhookDelivery{}, attrs)

      assert changeset.valid?
      assert get_field(changeset, :max_attempts) == 10
    end
  end

  describe "delivered_changeset/1" do
    setup do
      merchant = merchant_fixture()
      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id)
      delivery = webhook_delivery_fixture(webhook_endpoint_id: endpoint.id)
      {:ok, delivery: delivery}
    end

    test "marks delivery as delivered", %{delivery: delivery} do
      changeset = WebhookDelivery.delivered_changeset(delivery)

      assert get_change(changeset, :status) == "delivered"
      assert get_change(changeset, :attempts) == 1
      assert get_change(changeset, :completed_at) != nil
      assert get_change(changeset, :next_retry_at) == nil
    end

    test "sets last_attempt_at timestamp", %{delivery: delivery} do
      changeset = WebhookDelivery.delivered_changeset(delivery)

      last_attempt = get_change(changeset, :last_attempt_at)
      assert last_attempt != nil
      assert DateTime.diff(DateTime.utc_now(), last_attempt, :second) < 5
    end
  end

  describe "attempt_changeset/2" do
    setup do
      merchant = merchant_fixture()
      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id)
      delivery = webhook_delivery_fixture(webhook_endpoint_id: endpoint.id)
      {:ok, delivery: delivery}
    end

    test "marks as delivered on 2xx status", %{delivery: delivery} do
      response = %{status: 200, body: "OK", headers: %{"content-type" => "text/plain"}}
      changeset = WebhookDelivery.attempt_changeset(delivery, response)

      assert get_change(changeset, :status) == "delivered"
      assert get_change(changeset, :response_status) == 200
      assert get_change(changeset, :response_body) == "OK"
      assert get_change(changeset, :completed_at) != nil
      assert get_change(changeset, :next_retry_at) == nil
    end

    test "marks as retrying on non-2xx status with remaining attempts", %{delivery: delivery} do
      response = %{status: 500, body: "Internal Server Error", headers: %{}}
      changeset = WebhookDelivery.attempt_changeset(delivery, response)

      assert get_change(changeset, :status) == "retrying"
      assert get_change(changeset, :response_status) == 500
      assert get_change(changeset, :next_retry_at) != nil
    end

    test "marks as failed when max attempts reached", %{delivery: delivery} do
      # Set attempts to max - 1 so this attempt hits the limit
      delivery = %{delivery | attempts: 4, max_attempts: 5}
      response = %{status: 500, body: "Error", headers: %{}}
      changeset = WebhookDelivery.attempt_changeset(delivery, response)

      assert get_change(changeset, :status) == "failed"
      assert get_change(changeset, :completed_at) != nil
      assert get_change(changeset, :next_retry_at) == nil
    end

    test "records error message on failure", %{delivery: delivery} do
      response = %{status: nil, error: "Connection refused", headers: nil, body: nil}
      changeset = WebhookDelivery.attempt_changeset(delivery, response)

      assert get_change(changeset, :error_message) == "Connection refused"
    end

    test "truncates large response bodies", %{delivery: delivery} do
      large_body = String.duplicate("x", 5000)
      response = %{status: 200, body: large_body, headers: %{}}
      changeset = WebhookDelivery.attempt_changeset(delivery, response)

      body = get_change(changeset, :response_body)
      assert String.length(body) <= 4020  # 4000 + "... [truncated]"
      assert String.ends_with?(body, "... [truncated]")
    end
  end

  describe "fail_changeset/2" do
    test "permanently fails delivery with reason" do
      merchant = merchant_fixture()
      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id)
      delivery = webhook_delivery_fixture(webhook_endpoint_id: endpoint.id)

      changeset = WebhookDelivery.fail_changeset(delivery, "Endpoint disabled")

      assert get_change(changeset, :status) == "failed"
      assert get_change(changeset, :error_message) == "Endpoint disabled"
      assert get_change(changeset, :completed_at) != nil
      assert get_change(changeset, :next_retry_at) == nil
    end
  end

  describe "calculate_next_retry/1" do
    test "calculates exponential backoff delays" do
      now = DateTime.utc_now()

      # Attempt 1: ~30 seconds
      retry_1 = WebhookDelivery.calculate_next_retry(1)
      delay_1 = DateTime.diff(retry_1, now, :second)
      assert delay_1 >= 20 and delay_1 <= 40

      # Attempt 2: ~120 seconds (2 minutes), with ±20% jitter = 96-144
      retry_2 = WebhookDelivery.calculate_next_retry(2)
      delay_2 = DateTime.diff(retry_2, now, :second)
      assert delay_2 >= 90 and delay_2 <= 150

      # Attempt 3: ~480 seconds (8 minutes), with ±20% jitter = 384-576
      retry_3 = WebhookDelivery.calculate_next_retry(3)
      delay_3 = DateTime.diff(retry_3, now, :second)
      assert delay_3 >= 380 and delay_3 <= 580

      # Attempt 4: ~1920 seconds (32 minutes)
      retry_4 = WebhookDelivery.calculate_next_retry(4)
      delay_4 = DateTime.diff(retry_4, now, :second)
      assert delay_4 >= 1500 and delay_4 <= 2300
    end

    test "caps delay at 4 hours for high attempt counts" do
      now = DateTime.utc_now()
      max_delay = 4 * 60 * 60  # 4 hours in seconds

      # Very high attempt number should still be capped
      retry = WebhookDelivery.calculate_next_retry(10)
      delay = DateTime.diff(retry, now, :second)

      assert delay <= max_delay
    end
  end

  describe "retriable?/1" do
    test "returns true for pending deliveries with attempts remaining" do
      delivery = %WebhookDelivery{status: "pending", attempts: 2, max_attempts: 5}
      assert WebhookDelivery.retriable?(delivery)
    end

    test "returns true for retrying deliveries with attempts remaining" do
      delivery = %WebhookDelivery{status: "retrying", attempts: 3, max_attempts: 5}
      assert WebhookDelivery.retriable?(delivery)
    end

    test "returns false for delivered deliveries" do
      delivery = %WebhookDelivery{status: "delivered", attempts: 1, max_attempts: 5}
      refute WebhookDelivery.retriable?(delivery)
    end

    test "returns false for failed deliveries" do
      delivery = %WebhookDelivery{status: "failed", attempts: 5, max_attempts: 5}
      refute WebhookDelivery.retriable?(delivery)
    end

    test "returns false when max attempts reached" do
      delivery = %WebhookDelivery{status: "retrying", attempts: 5, max_attempts: 5}
      refute WebhookDelivery.retriable?(delivery)
    end
  end

  describe "complete?/1" do
    test "returns true for delivered status" do
      assert WebhookDelivery.complete?(%WebhookDelivery{status: "delivered"})
    end

    test "returns true for failed status" do
      assert WebhookDelivery.complete?(%WebhookDelivery{status: "failed"})
    end

    test "returns false for pending status" do
      refute WebhookDelivery.complete?(%WebhookDelivery{status: "pending"})
    end

    test "returns false for retrying status" do
      refute WebhookDelivery.complete?(%WebhookDelivery{status: "retrying"})
    end
  end

  describe "statuses/0" do
    test "returns all valid statuses" do
      statuses = WebhookDelivery.statuses()

      assert "pending" in statuses
      assert "delivered" in statuses
      assert "retrying" in statuses
      assert "failed" in statuses
    end
  end
end
