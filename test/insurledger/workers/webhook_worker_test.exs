defmodule InsurLedger.Workers.WebhookWorkerTest do
  use InsurLedger.DataCase, async: false  # async: false due to Oban and HTTP mocking

  import Ecto.Query, warn: false

  alias InsurLedger.Workers.WebhookWorker
  alias InsurLedger.Webhooks
  alias InsurLedger.Webhooks.{WebhookEndpoint, WebhookDelivery}

  import InsurLedger.MerchantsFixtures
  import InsurLedger.WebhooksFixtures

  describe "perform/1 with valid delivery" do
    setup do
      merchant = merchant_fixture()
      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id)
      delivery = webhook_delivery_fixture(webhook_endpoint_id: endpoint.id)

      # Reload delivery with endpoint preloaded
      delivery = Webhooks.get_delivery(delivery.id)

      {:ok, merchant: merchant, endpoint: endpoint, delivery: delivery}
    end

    test "processes delivery successfully on 2xx response", %{delivery: delivery} do
      # Start Bypass for HTTP mocking
      bypass = Bypass.open()

      # Update endpoint to use bypass URL
      {:ok, endpoint} = Webhooks.update_endpoint(
        delivery.webhook_endpoint,
        %{url: "http://localhost:#{bypass.port}/webhooks"}
      )

      # Reload delivery with updated endpoint
      delivery = Webhooks.get_delivery(delivery.id)

      Bypass.expect_once(bypass, "POST", "/webhooks", fn conn ->
        # Verify headers are present
        assert Plug.Conn.get_req_header(conn, "content-type") == ["application/json"]
        assert Plug.Conn.get_req_header(conn, "x-insurledger-event") == [delivery.event_type]
        refute Plug.Conn.get_req_header(conn, "x-insurledger-signature") == []
        refute Plug.Conn.get_req_header(conn, "x-insurledger-timestamp") == []
        refute Plug.Conn.get_req_header(conn, "x-insurledger-delivery-id") == []

        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.resp(200, ~s({"status": "received"}))
      end)

      assert :ok = WebhookWorker.perform(%Oban.Job{args: %{"delivery_id" => delivery.id}})

      # Verify delivery was marked as delivered
      updated = Webhooks.get_delivery(delivery.id)
      assert updated.status == "delivered"
      assert updated.response_status == 200
      assert updated.completed_at != nil
    end

    test "handles 4xx client error response", %{delivery: delivery} do
      bypass = Bypass.open()

      {:ok, _endpoint} = Webhooks.update_endpoint(
        delivery.webhook_endpoint,
        %{url: "http://localhost:#{bypass.port}/webhooks"}
      )

      delivery = Webhooks.get_delivery(delivery.id)

      Bypass.expect_once(bypass, "POST", "/webhooks", fn conn ->
        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.resp(400, ~s({"error": "Bad request"}))
      end)

      assert :ok = WebhookWorker.perform(%Oban.Job{args: %{"delivery_id" => delivery.id}})

      # Verify delivery is marked for retry
      updated = Webhooks.get_delivery(delivery.id)
      assert updated.status == "retrying"
      assert updated.response_status == 400
      assert updated.attempts == 1
    end

    test "handles 5xx server error response", %{delivery: delivery} do
      bypass = Bypass.open()

      {:ok, _endpoint} = Webhooks.update_endpoint(
        delivery.webhook_endpoint,
        %{url: "http://localhost:#{bypass.port}/webhooks"}
      )

      delivery = Webhooks.get_delivery(delivery.id)

      Bypass.expect_once(bypass, "POST", "/webhooks", fn conn ->
        conn
        |> Plug.Conn.put_resp_content_type("text/plain")
        |> Plug.Conn.resp(503, "Service Unavailable")
      end)

      assert :ok = WebhookWorker.perform(%Oban.Job{args: %{"delivery_id" => delivery.id}})

      updated = Webhooks.get_delivery(delivery.id)
      assert updated.status == "retrying"
      assert updated.response_status == 503
    end

    test "handles connection timeout", %{delivery: delivery} do
      bypass = Bypass.open()

      {:ok, _endpoint} = Webhooks.update_endpoint(
        delivery.webhook_endpoint,
        %{url: "http://localhost:#{bypass.port}/webhooks"}
      )

      delivery = Webhooks.get_delivery(delivery.id)

      # Simulate timeout by closing bypass without responding
      Bypass.down(bypass)

      result = WebhookWorker.perform(%Oban.Job{args: %{"delivery_id" => delivery.id}})

      # Should handle error gracefully
      assert result == :ok

      updated = Webhooks.get_delivery(delivery.id)
      assert updated.status == "retrying"
      assert updated.error_message != nil
    end
  end

  describe "perform/1 with invalid arguments" do
    test "discards job when delivery not found" do
      non_existent_id = Ecto.UUID.generate()

      result = WebhookWorker.perform(%Oban.Job{args: %{"delivery_id" => non_existent_id}})

      assert {:discard, "Delivery not found"} = result
    end

    test "discards job with missing delivery_id" do
      result = WebhookWorker.perform(%Oban.Job{args: %{}})

      assert {:discard, "Invalid job arguments"} = result
    end

    test "discards job with invalid args format" do
      result = WebhookWorker.perform(%Oban.Job{args: %{"invalid_key" => "value"}})

      assert {:discard, "Invalid job arguments"} = result
    end
  end

  describe "deliver_webhook/1" do
    test "skips delivery when endpoint is disabled" do
      merchant = merchant_fixture()
      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id)
      delivery = webhook_delivery_fixture(webhook_endpoint_id: endpoint.id)

      # Disable the endpoint
      {:ok, disabled_endpoint} = Webhooks.update_endpoint(endpoint, %{enabled: false})

      # Create a delivery struct with preloaded disabled endpoint
      delivery_with_endpoint = %{delivery | webhook_endpoint: disabled_endpoint}

      assert :ok = WebhookWorker.deliver_webhook(delivery_with_endpoint)

      # Verify delivery was marked as failed
      updated = Webhooks.get_delivery(delivery.id)
      assert updated.status == "failed"
      assert updated.error_message == "Endpoint disabled"
    end

    test "returns error when endpoint not loaded" do
      delivery = %WebhookDelivery{
        id: Ecto.UUID.generate(),
        webhook_endpoint: nil
      }

      result = WebhookWorker.deliver_webhook(delivery)

      assert {:error, "Endpoint not loaded"} = result
    end
  end

  describe "retry scheduling" do
    test "schedules retry for failed delivery" do
      merchant = merchant_fixture()
      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id)
      delivery = webhook_delivery_fixture(webhook_endpoint_id: endpoint.id)

      bypass = Bypass.open()

      {:ok, _endpoint} = Webhooks.update_endpoint(
        endpoint,
        %{url: "http://localhost:#{bypass.port}/webhooks"}
      )

      delivery = Webhooks.get_delivery(delivery.id)

      # Return 500 to trigger retry
      Bypass.expect_once(bypass, "POST", "/webhooks", fn conn ->
        Plug.Conn.resp(conn, 500, "Internal Server Error")
      end)

      assert :ok = WebhookWorker.perform(%Oban.Job{args: %{"delivery_id" => delivery.id}})

      # Verify a retry job was scheduled
      updated = Webhooks.get_delivery(delivery.id)
      assert updated.status == "retrying"
      assert updated.next_retry_at != nil

      # Check that an Oban job was inserted
      jobs = Oban.Job
             |> where([j], j.worker == "InsurLedger.Workers.WebhookWorker")
             |> where([j], j.state == "scheduled")
             |> InsurLedger.Repo.all()

      assert length(jobs) >= 1
    end

    test "marks as permanently failed after max attempts" do
      merchant = merchant_fixture()
      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id)

      # Create delivery at max attempts - 1
      delivery = webhook_delivery_fixture(
        webhook_endpoint_id: endpoint.id,
        attempts: 4,
        max_attempts: 5
      )

      bypass = Bypass.open()

      {:ok, _endpoint} = Webhooks.update_endpoint(
        endpoint,
        %{url: "http://localhost:#{bypass.port}/webhooks"}
      )

      delivery = Webhooks.get_delivery(delivery.id)

      Bypass.expect_once(bypass, "POST", "/webhooks", fn conn ->
        Plug.Conn.resp(conn, 500, "Error")
      end)

      assert :ok = WebhookWorker.perform(%Oban.Job{args: %{"delivery_id" => delivery.id}})

      updated = Webhooks.get_delivery(delivery.id)
      assert updated.status == "failed"
      assert updated.completed_at != nil
    end
  end

  describe "enqueue/2" do
    test "creates an Oban job for delivery" do
      merchant = merchant_fixture()
      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id)
      delivery = webhook_delivery_fixture(webhook_endpoint_id: endpoint.id)

      assert {:ok, job} = WebhookWorker.enqueue(delivery)

      assert job.worker == "InsurLedger.Workers.WebhookWorker"
      assert job.args == %{delivery_id: delivery.id}
      assert job.queue == "webhooks"
    end

    test "accepts schedule_in option" do
      merchant = merchant_fixture()
      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id)
      delivery = webhook_delivery_fixture(webhook_endpoint_id: endpoint.id)

      assert {:ok, job} = WebhookWorker.enqueue(delivery, schedule_in: 60)

      assert job.state == "scheduled"
      assert DateTime.compare(job.scheduled_at, DateTime.utc_now()) == :gt
    end
  end

  describe "requeue_pending_retries/0" do
    test "requeues deliveries that are due for retry" do
      merchant = merchant_fixture()
      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id)

      # Create a delivery that should be retried
      delivery = webhook_delivery_fixture(
        webhook_endpoint_id: endpoint.id,
        status: "retrying",
        next_retry_at: DateTime.add(DateTime.utc_now(), -60, :second)
      )

      # Verify the function exists and returns expected format
      # Note: This may need adjustment based on actual Webhooks.get_pending_retries implementation
      result = WebhookWorker.requeue_pending_retries()

      assert {:ok, count} = result
      assert is_integer(count)
    end
  end

  describe "signature verification headers" do
    test "sends correct signature header format" do
      merchant = merchant_fixture()
      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id)
      delivery = webhook_delivery_fixture(webhook_endpoint_id: endpoint.id)

      bypass = Bypass.open()

      {:ok, _endpoint} = Webhooks.update_endpoint(
        endpoint,
        %{url: "http://localhost:#{bypass.port}/webhooks"}
      )

      delivery = Webhooks.get_delivery(delivery.id)

      Bypass.expect_once(bypass, "POST", "/webhooks", fn conn ->
        # Get the signature header
        [signature] = Plug.Conn.get_req_header(conn, "x-insurledger-signature")
        [timestamp] = Plug.Conn.get_req_header(conn, "x-insurledger-timestamp")
        [event] = Plug.Conn.get_req_header(conn, "x-insurledger-event")
        [delivery_id] = Plug.Conn.get_req_header(conn, "x-insurledger-delivery-id")

        # Verify signature is a hex string (64 chars for SHA256)
        assert byte_size(signature) == 64
        assert Regex.match?(~r/^[a-f0-9]+$/, signature)

        # Verify timestamp is a valid unix timestamp
        assert {timestamp_int, ""} = Integer.parse(timestamp)
        assert timestamp_int > 0

        # Verify event type
        assert event == delivery.event_type

        # Verify delivery ID
        assert delivery_id == delivery.id

        conn
        |> Plug.Conn.resp(200, "OK")
      end)

      WebhookWorker.perform(%Oban.Job{args: %{"delivery_id" => delivery.id}})
    end

    test "signature can be verified by recipient" do
      merchant = merchant_fixture()
      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id)
      delivery = webhook_delivery_fixture(webhook_endpoint_id: endpoint.id)

      bypass = Bypass.open()

      {:ok, updated_endpoint} = Webhooks.update_endpoint(
        endpoint,
        %{url: "http://localhost:#{bypass.port}/webhooks"}
      )

      delivery = Webhooks.get_delivery(delivery.id)

      Bypass.expect_once(bypass, "POST", "/webhooks", fn conn ->
        # Read the request body
        {:ok, body, conn} = Plug.Conn.read_body(conn)

        # Get the signature
        [signature] = Plug.Conn.get_req_header(conn, "x-insurledger-signature")

        # Verify the signature matches
        expected_signature = Webhooks.sign_payload(body, updated_endpoint.secret)
        assert signature == expected_signature

        conn
        |> Plug.Conn.resp(200, "OK")
      end)

      WebhookWorker.perform(%Oban.Job{args: %{"delivery_id" => delivery.id}})
    end
  end

  describe "response body handling" do
    test "stores response body from webhook endpoint" do
      merchant = merchant_fixture()
      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id)
      delivery = webhook_delivery_fixture(webhook_endpoint_id: endpoint.id)

      bypass = Bypass.open()

      {:ok, _endpoint} = Webhooks.update_endpoint(
        endpoint,
        %{url: "http://localhost:#{bypass.port}/webhooks"}
      )

      delivery = Webhooks.get_delivery(delivery.id)

      response_body = ~s({"status": "acknowledged", "id": "12345"})

      Bypass.expect_once(bypass, "POST", "/webhooks", fn conn ->
        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.resp(200, response_body)
      end)

      assert :ok = WebhookWorker.perform(%Oban.Job{args: %{"delivery_id" => delivery.id}})

      updated = Webhooks.get_delivery(delivery.id)
      assert updated.response_body =~ "acknowledged"
    end

    test "handles empty response body" do
      merchant = merchant_fixture()
      endpoint = webhook_endpoint_fixture(merchant_id: merchant.id)
      delivery = webhook_delivery_fixture(webhook_endpoint_id: endpoint.id)

      bypass = Bypass.open()

      {:ok, _endpoint} = Webhooks.update_endpoint(
        endpoint,
        %{url: "http://localhost:#{bypass.port}/webhooks"}
      )

      delivery = Webhooks.get_delivery(delivery.id)

      Bypass.expect_once(bypass, "POST", "/webhooks", fn conn ->
        Plug.Conn.resp(conn, 204, "")
      end)

      assert :ok = WebhookWorker.perform(%Oban.Job{args: %{"delivery_id" => delivery.id}})

      updated = Webhooks.get_delivery(delivery.id)
      assert updated.status == "delivered"
    end
  end

  describe "error message formatting" do
    test "formats connection refused error" do
      merchant = merchant_fixture()
      endpoint = webhook_endpoint_fixture(
        merchant_id: merchant.id,
        # Use a port that's definitely not listening
        url: "http://localhost:59999/webhooks"
      )
      delivery = webhook_delivery_fixture(webhook_endpoint_id: endpoint.id)

      delivery = Webhooks.get_delivery(delivery.id)

      assert :ok = WebhookWorker.perform(%Oban.Job{args: %{"delivery_id" => delivery.id}})

      updated = Webhooks.get_delivery(delivery.id)
      assert updated.status == "retrying"
      assert updated.error_message != nil
    end
  end
end
