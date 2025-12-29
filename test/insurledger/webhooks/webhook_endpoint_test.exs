defmodule InsurLedger.Webhooks.WebhookEndpointTest do
  use InsurLedger.DataCase, async: true

  alias InsurLedger.Webhooks.WebhookEndpoint

  import InsurLedger.MerchantsFixtures

  describe "changeset/2" do
    setup do
      merchant = merchant_fixture()
      {:ok, merchant: merchant}
    end

    test "creates valid changeset with required fields", %{merchant: merchant} do
      attrs = %{
        merchant_id: merchant.id,
        url: "https://example.com/webhooks",
        events: ["payment.completed"]
      }

      changeset = WebhookEndpoint.changeset(%WebhookEndpoint{}, attrs)

      assert changeset.valid?
      assert get_field(changeset, :merchant_id) == merchant.id
      assert get_field(changeset, :url) == "https://example.com/webhooks"
      assert get_field(changeset, :events) == ["payment.completed"]
      assert get_field(changeset, :enabled) == true
    end

    test "auto-generates secret if not provided", %{merchant: merchant} do
      attrs = %{
        merchant_id: merchant.id,
        url: "https://example.com/webhooks",
        events: ["payment.completed"]
      }

      changeset = WebhookEndpoint.changeset(%WebhookEndpoint{}, attrs)

      secret = get_field(changeset, :secret)
      assert is_binary(secret)
      assert byte_size(secret) >= 32
    end

    test "uses provided secret", %{merchant: merchant} do
      custom_secret = "my_custom_secret_key_12345"

      attrs = %{
        merchant_id: merchant.id,
        url: "https://example.com/webhooks",
        events: ["payment.completed"],
        secret: custom_secret
      }

      changeset = WebhookEndpoint.changeset(%WebhookEndpoint{}, attrs)

      assert get_field(changeset, :secret) == custom_secret
    end

    test "validates required fields", %{merchant: _merchant} do
      changeset = WebhookEndpoint.changeset(%WebhookEndpoint{}, %{})

      refute changeset.valid?
      assert "can't be blank" in errors_on(changeset).merchant_id
      assert "can't be blank" in errors_on(changeset).url
      assert "must have at least one event" in errors_on(changeset).events
    end

    test "validates URL format - rejects invalid URLs", %{merchant: merchant} do
      attrs = %{
        merchant_id: merchant.id,
        url: "not-a-valid-url",
        events: ["payment.completed"]
      }

      changeset = WebhookEndpoint.changeset(%WebhookEndpoint{}, attrs)

      refute changeset.valid?
      assert "must be a valid HTTP(S) URL" in errors_on(changeset).url
    end

    test "validates URL format - accepts HTTPS URLs", %{merchant: merchant} do
      attrs = %{
        merchant_id: merchant.id,
        url: "https://secure.example.com/webhooks",
        events: ["payment.completed"]
      }

      changeset = WebhookEndpoint.changeset(%WebhookEndpoint{}, attrs)

      assert changeset.valid?
    end

    test "validates URL format - accepts HTTP URLs (for development)", %{merchant: merchant} do
      attrs = %{
        merchant_id: merchant.id,
        url: "http://localhost:4000/webhooks",
        events: ["payment.completed"]
      }

      changeset = WebhookEndpoint.changeset(%WebhookEndpoint{}, attrs)

      assert changeset.valid?
    end

    test "validates events - rejects invalid event types", %{merchant: merchant} do
      attrs = %{
        merchant_id: merchant.id,
        url: "https://example.com/webhooks",
        events: ["invalid.event", "payment.completed"]
      }

      changeset = WebhookEndpoint.changeset(%WebhookEndpoint{}, attrs)

      refute changeset.valid?
      assert errors_on(changeset).events != []
    end

    test "validates events - accepts all valid event types", %{merchant: merchant} do
      valid_events = WebhookEndpoint.valid_events()

      attrs = %{
        merchant_id: merchant.id,
        url: "https://example.com/webhooks",
        events: valid_events
      }

      changeset = WebhookEndpoint.changeset(%WebhookEndpoint{}, attrs)

      assert changeset.valid?
    end

    test "allows optional description", %{merchant: merchant} do
      attrs = %{
        merchant_id: merchant.id,
        url: "https://example.com/webhooks",
        events: ["payment.completed"],
        description: "Production webhook endpoint"
      }

      changeset = WebhookEndpoint.changeset(%WebhookEndpoint{}, attrs)

      assert changeset.valid?
      assert get_field(changeset, :description) == "Production webhook endpoint"
    end
  end

  describe "update_changeset/2" do
    setup do
      merchant = merchant_fixture()

      {:ok, endpoint} =
        %WebhookEndpoint{}
        |> WebhookEndpoint.changeset(%{
          merchant_id: merchant.id,
          url: "https://example.com/webhooks",
          events: ["payment.completed"]
        })
        |> InsurLedger.Repo.insert()

      {:ok, endpoint: endpoint}
    end

    test "updates URL and events", %{endpoint: endpoint} do
      attrs = %{
        url: "https://new-url.example.com/webhooks",
        events: ["payment.completed", "payment.failed"]
      }

      changeset = WebhookEndpoint.update_changeset(endpoint, attrs)

      assert changeset.valid?
      assert get_change(changeset, :url) == "https://new-url.example.com/webhooks"
      assert get_change(changeset, :events) == ["payment.completed", "payment.failed"]
    end

    test "cannot change merchant_id", %{endpoint: endpoint} do
      new_merchant = merchant_fixture()
      attrs = %{merchant_id: new_merchant.id}

      changeset = WebhookEndpoint.update_changeset(endpoint, attrs)

      # merchant_id should not be in the changeset
      refute Map.has_key?(changeset.changes, :merchant_id)
    end

    test "can disable endpoint", %{endpoint: endpoint} do
      changeset = WebhookEndpoint.update_changeset(endpoint, %{enabled: false})

      assert changeset.valid?
      assert get_change(changeset, :enabled) == false
    end
  end

  describe "success_changeset/1" do
    setup do
      merchant = merchant_fixture()

      {:ok, endpoint} =
        %WebhookEndpoint{}
        |> WebhookEndpoint.changeset(%{
          merchant_id: merchant.id,
          url: "https://example.com/webhooks",
          events: ["payment.completed"]
        })
        |> InsurLedger.Repo.insert()

      {:ok, endpoint: endpoint}
    end

    test "resets consecutive failures to 0", %{endpoint: endpoint} do
      # Simulate some failures first
      endpoint = %{endpoint | consecutive_failures: 5}

      changeset = WebhookEndpoint.success_changeset(endpoint)

      assert get_change(changeset, :consecutive_failures) == 0
    end

    test "sets last_success_at timestamp", %{endpoint: endpoint} do
      changeset = WebhookEndpoint.success_changeset(endpoint)

      last_success = get_change(changeset, :last_success_at)
      assert last_success != nil
      assert DateTime.diff(DateTime.utc_now(), last_success, :second) < 5
    end

    test "ensures endpoint is enabled", %{endpoint: endpoint} do
      endpoint = %{endpoint | enabled: false, disabled_at: DateTime.utc_now()}

      changeset = WebhookEndpoint.success_changeset(endpoint)

      assert get_change(changeset, :enabled) == true
      assert get_change(changeset, :disabled_at) == nil
    end
  end

  describe "failure_changeset/1" do
    setup do
      merchant = merchant_fixture()

      {:ok, endpoint} =
        %WebhookEndpoint{}
        |> WebhookEndpoint.changeset(%{
          merchant_id: merchant.id,
          url: "https://example.com/webhooks",
          events: ["payment.completed"]
        })
        |> InsurLedger.Repo.insert()

      {:ok, endpoint: endpoint}
    end

    test "increments consecutive failures", %{endpoint: endpoint} do
      changeset = WebhookEndpoint.failure_changeset(endpoint)

      assert get_change(changeset, :consecutive_failures) == 1
    end

    test "sets last_failure_at timestamp", %{endpoint: endpoint} do
      changeset = WebhookEndpoint.failure_changeset(endpoint)

      last_failure = get_change(changeset, :last_failure_at)
      assert last_failure != nil
    end

    test "does not disable endpoint before 10 failures", %{endpoint: endpoint} do
      endpoint = %{endpoint | consecutive_failures: 8}

      changeset = WebhookEndpoint.failure_changeset(endpoint)

      assert get_change(changeset, :consecutive_failures) == 9
      refute Map.has_key?(changeset.changes, :enabled)
    end

    test "disables endpoint after 10 consecutive failures", %{endpoint: endpoint} do
      endpoint = %{endpoint | consecutive_failures: 9}

      changeset = WebhookEndpoint.failure_changeset(endpoint)

      assert get_change(changeset, :consecutive_failures) == 10
      assert get_change(changeset, :enabled) == false
      assert get_change(changeset, :disabled_at) != nil
    end
  end

  describe "enable_changeset/1" do
    test "re-enables a disabled endpoint" do
      merchant = merchant_fixture()

      {:ok, endpoint} =
        %WebhookEndpoint{}
        |> WebhookEndpoint.changeset(%{
          merchant_id: merchant.id,
          url: "https://example.com/webhooks",
          events: ["payment.completed"]
        })
        |> InsurLedger.Repo.insert()

      endpoint = %{endpoint | enabled: false, consecutive_failures: 10, disabled_at: DateTime.utc_now()}

      changeset = WebhookEndpoint.enable_changeset(endpoint)

      assert get_change(changeset, :enabled) == true
      assert get_change(changeset, :disabled_at) == nil
      assert get_change(changeset, :consecutive_failures) == 0
    end
  end

  describe "valid_events/0" do
    test "returns all valid event types" do
      events = WebhookEndpoint.valid_events()

      assert "payment.completed" in events
      assert "payment.failed" in events
      assert "payment.refunded" in events
      assert "terminal.created" in events
      assert "settlement.completed" in events
    end
  end

  describe "subscribed_to?/2" do
    test "returns true when endpoint is subscribed to event" do
      endpoint = %WebhookEndpoint{events: ["payment.completed", "payment.failed"]}

      assert WebhookEndpoint.subscribed_to?(endpoint, "payment.completed")
      assert WebhookEndpoint.subscribed_to?(endpoint, "payment.failed")
    end

    test "returns false when endpoint is not subscribed to event" do
      endpoint = %WebhookEndpoint{events: ["payment.completed"]}

      refute WebhookEndpoint.subscribed_to?(endpoint, "payment.failed")
      refute WebhookEndpoint.subscribed_to?(endpoint, "terminal.created")
    end
  end
end
