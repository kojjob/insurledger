defmodule InsurLedger.RiskTest do
  @moduledoc """
  Tests for the Risk context.
  """
  use InsurLedger.DataCase, async: true

  alias InsurLedger.Risk
  alias InsurLedger.Risk.{Limit, VelocityWindow, BlockedEntity}
  alias InsurLedger.Accounts

  # ============================================================================
  # Test Fixtures
  # ============================================================================

  defp create_user(phone_suffix \\ nil) do
    suffix = phone_suffix || random_phone_suffix()

    {:ok, user} =
      Accounts.register_user(%{
        phone: "+233244#{suffix}",
        pin: "1234",
        pin_confirmation: "1234",
        first_name: "Test",
        last_name: "User"
      })

    {:ok, user} = Accounts.verify_phone(user)
    user
  end

  defp random_phone_suffix do
    :rand.uniform(999_999) |> Integer.to_string() |> String.pad_leading(6, "0")
  end

  # ============================================================================
  # Risk Limits Management Tests
  # ============================================================================

  describe "get_or_create_limits/1" do
    test "creates default limits for new user" do
      user = create_user()

      assert {:ok, limits} = Risk.get_or_create_limits(user.id)
      assert limits.user_id == user.id
      assert limits.single_transaction_limit == 500_000  # 5,000 GHS
      assert limits.daily_limit == 2_000_000  # 20,000 GHS
      assert limits.p2p_single_limit == 200_000  # 2,000 GHS
    end

    test "returns existing limits for existing user" do
      user = create_user()

      {:ok, limits1} = Risk.get_or_create_limits(user.id)
      {:ok, limits2} = Risk.get_or_create_limits(user.id)

      assert limits1.id == limits2.id
    end
  end

  describe "get_limits/1" do
    test "returns nil for user without limits" do
      user = create_user()
      assert Risk.get_limits(user.id) == nil
    end

    test "returns limits for user with limits" do
      user = create_user()
      {:ok, _} = Risk.get_or_create_limits(user.id)

      assert %Limit{} = Risk.get_limits(user.id)
    end
  end

  describe "update_limits/2" do
    test "updates user limits" do
      user = create_user()
      {:ok, limits} = Risk.get_or_create_limits(user.id)

      assert {:ok, updated} = Risk.update_limits(limits, %{daily_limit: 5_000_000})
      assert updated.daily_limit == 5_000_000
    end

    test "validates limit hierarchy" do
      user = create_user()
      {:ok, limits} = Risk.get_or_create_limits(user.id)

      # Daily cannot exceed weekly
      assert {:error, changeset} =
               Risk.update_limits(limits, %{daily_limit: 50_000_000, weekly_limit: 10_000_000})

      assert "must be less than or equal to weekly limit" in errors_on(changeset).daily_limit
    end
  end

  describe "apply_override/4" do
    test "applies admin override with multiplier" do
      user = create_user()
      {:ok, limits} = Risk.get_or_create_limits(user.id)

      assert {:ok, updated} =
               Risk.apply_override(limits, Decimal.new("2.0"), "VIP customer upgrade")

      assert Decimal.eq?(updated.limit_multiplier, Decimal.new("2.0"))
      assert updated.override_reason == "VIP customer upgrade"
    end

    test "applies temporary override with expiration" do
      user = create_user()
      {:ok, limits} = Risk.get_or_create_limits(user.id)

      expires_at =
        DateTime.utc_now()
        |> DateTime.add(7 * 24 * 3600, :second)
        |> DateTime.truncate(:second)

      assert {:ok, updated} =
               Risk.apply_override(limits, Decimal.new("1.5"), "Promotional period", expires_at)

      assert updated.override_expires_at != nil
    end
  end

  describe "clear_override/1" do
    test "clears admin override" do
      user = create_user()
      {:ok, limits} = Risk.get_or_create_limits(user.id)
      {:ok, limits} = Risk.apply_override(limits, Decimal.new("2.0"), "VIP upgrade")

      assert {:ok, cleared} = Risk.clear_override(limits)
      assert Decimal.eq?(cleared.limit_multiplier, Decimal.new("1.0"))
      assert cleared.override_reason == nil
    end
  end

  # ============================================================================
  # Velocity Tracking Tests
  # ============================================================================

  describe "record_transaction/3" do
    test "creates velocity windows for first transaction" do
      user = create_user()

      assert :ok = Risk.record_transaction(user.id, 100_000)

      velocity = Risk.get_velocity(user.id)
      assert velocity.daily.total_amount == 100_000
      assert velocity.daily.transaction_count == 1
      assert velocity.weekly.total_amount == 100_000
      assert velocity.monthly.total_amount == 100_000
    end

    test "accumulates transactions in existing windows" do
      user = create_user()

      :ok = Risk.record_transaction(user.id, 100_000)
      :ok = Risk.record_transaction(user.id, 50_000)

      velocity = Risk.get_velocity(user.id)
      assert velocity.daily.total_amount == 150_000
      assert velocity.daily.transaction_count == 2
    end

    test "tracks P2P transactions separately" do
      user = create_user()

      :ok = Risk.record_transaction(user.id, 100_000, type: :p2p)

      velocity = Risk.get_velocity(user.id)
      assert velocity.daily.total_amount == 100_000
      assert velocity.daily.p2p_amount == 100_000
      assert velocity.daily.p2p_count == 1
    end

    test "tracks cross-border transactions separately" do
      user = create_user()

      :ok = Risk.record_transaction(user.id, 200_000, type: :cross_border)

      velocity = Risk.get_velocity(user.id)
      assert velocity.daily.total_amount == 200_000
      assert velocity.daily.cross_border_amount == 200_000
      assert velocity.daily.cross_border_count == 1
    end

    test "tracks largest transaction" do
      user = create_user()

      :ok = Risk.record_transaction(user.id, 50_000)
      :ok = Risk.record_transaction(user.id, 200_000)
      :ok = Risk.record_transaction(user.id, 100_000)

      velocity = Risk.get_velocity(user.id)
      assert velocity.daily.largest_transaction == 200_000
    end

    test "tracks unique recipients" do
      user = create_user()
      recipient1 = Ecto.UUID.generate()
      recipient2 = Ecto.UUID.generate()

      :ok = Risk.record_transaction(user.id, 50_000, recipient: recipient1)
      :ok = Risk.record_transaction(user.id, 50_000, recipient: recipient1)  # Same recipient
      :ok = Risk.record_transaction(user.id, 50_000, recipient: recipient2)

      velocity = Risk.get_velocity(user.id)
      assert length(velocity.daily.unique_recipients) == 2
    end
  end

  describe "get_velocity/1" do
    test "returns empty map for user without transactions" do
      user = create_user()
      assert Risk.get_velocity(user.id) == %{}
    end
  end

  # ============================================================================
  # Blocked Entities Tests
  # ============================================================================

  describe "block_entity/4" do
    test "blocks a phone number permanently" do
      assert {:ok, blocked} = Risk.block_entity("phone", "+233244123456", "Fraud detected")

      assert blocked.entity_type == "phone"
      assert blocked.entity_value == "+233244123456"
      assert blocked.reason == "Fraud detected"
      assert blocked.expires_at == nil
    end

    test "blocks an IP address temporarily" do
      expires_at = BlockedEntity.expires_in(24, :hours)

      assert {:ok, blocked} =
               Risk.block_entity("ip", "192.168.1.100", "Suspicious activity", expires_at: expires_at)

      assert blocked.expires_at != nil
    end

    test "blocks a device fingerprint" do
      assert {:ok, _} = Risk.block_entity("device", "abc123def456", "Multiple fraud accounts")
    end

    test "blocks a user ID" do
      user = create_user()
      assert {:ok, _} = Risk.block_entity("user", user.id, "Account compromised")
    end

    test "validates phone number format" do
      assert {:error, changeset} = Risk.block_entity("phone", "invalid", "Test")
      assert "must be a valid phone number" in errors_on(changeset).entity_value
    end

    test "validates IP address format" do
      assert {:error, changeset} = Risk.block_entity("ip", "not-an-ip", "Test")
      assert "must be a valid IP address" in errors_on(changeset).entity_value
    end
  end

  describe "blocked?/2" do
    test "returns true for blocked entity" do
      {:ok, _} = Risk.block_entity("phone", "+233244111111", "Test block")
      assert Risk.blocked?("phone", "+233244111111") == true
    end

    test "returns false for non-blocked entity" do
      assert Risk.blocked?("phone", "+233244999999") == false
    end

    test "returns false for expired block" do
      # Create a block that's already expired (we need to insert directly)
      expired_at =
        DateTime.utc_now()
        |> DateTime.add(-3600, :second)
        |> DateTime.truncate(:second)

      future_time =
        DateTime.utc_now()
        |> DateTime.add(3600, :second)
        |> DateTime.truncate(:second)

      %BlockedEntity{}
      |> BlockedEntity.changeset(%{
        entity_type: "phone",
        entity_value: "+233244222222",
        reason: "Test",
        expires_at: future_time
      })
      |> Repo.insert!()
      |> Ecto.Changeset.change(%{expires_at: expired_at})
      |> Repo.update!()

      assert Risk.blocked?("phone", "+233244222222") == false
    end
  end

  describe "unblock_entity/2" do
    test "removes a blocked entity" do
      {:ok, _} = Risk.block_entity("phone", "+233244333333", "Test block")
      assert Risk.blocked?("phone", "+233244333333") == true

      {:ok, 1} = Risk.unblock_entity("phone", "+233244333333")
      assert Risk.blocked?("phone", "+233244333333") == false
    end
  end

  describe "find_blocked/1" do
    test "finds first blocked entity from list" do
      {:ok, _} = Risk.block_entity("phone", "+233244444444", "Blocked phone")

      result = Risk.find_blocked([
        {"ip", "10.0.0.1"},
        {"phone", "+233244444444"},
        {"device", "device123"}
      ])

      assert result.entity_type == "phone"
      assert result.entity_value == "+233244444444"
    end

    test "returns nil when no entities are blocked" do
      result = Risk.find_blocked([
        {"ip", "10.0.0.1"},
        {"phone", "+233244555555"}
      ])

      assert result == nil
    end
  end

  describe "list_blocked/1" do
    test "lists all blocked entities" do
      {:ok, _} = Risk.block_entity("phone", "+233244666666", "Test 1")
      {:ok, _} = Risk.block_entity("ip", "10.0.0.2", "Test 2")

      blocked = Risk.list_blocked()
      assert length(blocked) >= 2
    end

    test "filters by entity type" do
      {:ok, _} = Risk.block_entity("phone", "+233244777777", "Test")
      {:ok, _} = Risk.block_entity("ip", "10.0.0.3", "Test")

      phones = Risk.list_blocked(type: "phone")
      assert Enum.all?(phones, fn b -> b.entity_type == "phone" end)
    end
  end

  describe "cleanup_expired_blocks/0" do
    test "removes expired blocks" do
      # Create an expired block
      expired_at =
        DateTime.utc_now()
        |> DateTime.add(-3600, :second)
        |> DateTime.truncate(:second)

      future_time =
        DateTime.utc_now()
        |> DateTime.add(3600, :second)
        |> DateTime.truncate(:second)

      %BlockedEntity{}
      |> BlockedEntity.changeset(%{
        entity_type: "phone",
        entity_value: "+233244888888",
        reason: "Test",
        expires_at: future_time
      })
      |> Repo.insert!()
      |> Ecto.Changeset.change(%{expires_at: expired_at})
      |> Repo.update!()

      {:ok, count} = Risk.cleanup_expired_blocks()
      assert count >= 1
    end
  end

  # ============================================================================
  # Risk Assessment Tests
  # ============================================================================

  describe "assess_transaction/4" do
    test "allows transaction within limits" do
      user = create_user()

      assert {:ok, :allowed} = Risk.assess_transaction(user.id, 100_000, :merchant)
    end

    test "blocks transaction when user is blocked" do
      user = create_user()
      {:ok, _} = Risk.block_entity("user", user.id, "Account frozen")

      assert {:error, :blocked, "Account frozen"} =
               Risk.assess_transaction(user.id, 100_000, :merchant)
    end

    test "blocks transaction when phone is blocked" do
      user = create_user()
      {:ok, _} = Risk.block_entity("phone", user.phone, "Phone blocklisted")

      assert {:error, :blocked, _} =
               Risk.assess_transaction(user.id, 100_000, :merchant, phone: user.phone)
    end

    test "blocks transaction when IP is blocked" do
      user = create_user()
      {:ok, _} = Risk.block_entity("ip", "192.168.1.50", "IP blocklisted")

      assert {:error, :blocked, _} =
               Risk.assess_transaction(user.id, 100_000, :merchant, ip: "192.168.1.50")
    end

    test "rejects transaction exceeding single transaction limit" do
      user = create_user()

      assert {:error, :limit_exceeded, %{type: :single_transaction}} =
               Risk.assess_transaction(user.id, 600_000, :merchant)  # Over 5,000 GHS
    end

    test "rejects P2P transaction exceeding P2P single limit" do
      user = create_user()

      assert {:error, :limit_exceeded, %{type: :p2p_single}} =
               Risk.assess_transaction(user.id, 250_000, :p2p)  # Over 2,000 GHS
    end

    test "rejects transaction exceeding daily limit" do
      user = create_user()

      # Record transactions to approach daily limit
      :ok = Risk.record_transaction(user.id, 1_900_000)

      assert {:error, :limit_exceeded, %{type: :daily_limit}} =
               Risk.assess_transaction(user.id, 200_000, :merchant)
    end

    test "rejects transaction exceeding daily transaction count" do
      user = create_user()
      {:ok, limits} = Risk.get_or_create_limits(user.id)

      # Set a low count limit for testing
      {:ok, _} = Risk.update_limits(limits, %{daily_transaction_count: 3})

      # Record 3 transactions
      :ok = Risk.record_transaction(user.id, 10_000)
      :ok = Risk.record_transaction(user.id, 10_000)
      :ok = Risk.record_transaction(user.id, 10_000)

      assert {:error, :limit_exceeded, %{type: :daily_transaction_count}} =
               Risk.assess_transaction(user.id, 10_000, :merchant)
    end

    test "respects limit multiplier for premium users" do
      user = create_user()
      {:ok, limits} = Risk.get_or_create_limits(user.id)
      {:ok, _} = Risk.apply_override(limits, Decimal.new("2.0"), "Premium upgrade")

      # Now single transaction limit is 10,000 GHS (2x 5,000)
      assert {:ok, :allowed} = Risk.assess_transaction(user.id, 700_000, :merchant)
    end
  end

  describe "calculate_risk_score/4" do
    test "returns low score for simple transaction" do
      user = create_user()

      score = Risk.calculate_risk_score(user.id, 10_000, :merchant)
      assert score < 0.3
    end

    test "returns higher score for new device" do
      user = create_user()

      score = Risk.calculate_risk_score(user.id, 10_000, :merchant, new_device: true)
      assert score >= 0.2
    end

    test "returns higher score for cross-border transaction" do
      user = create_user()

      score_merchant = Risk.calculate_risk_score(user.id, 100_000, :merchant)
      score_cross = Risk.calculate_risk_score(user.id, 100_000, :cross_border)

      assert score_cross > score_merchant
    end

    test "returns higher score for large transaction relative to limit" do
      user = create_user()

      score_small = Risk.calculate_risk_score(user.id, 10_000, :merchant)
      score_large = Risk.calculate_risk_score(user.id, 400_000, :merchant)  # 80% of limit

      assert score_large > score_small
    end

    test "returns higher score as velocity increases" do
      user = create_user()

      score_before = Risk.calculate_risk_score(user.id, 100_000, :merchant)

      # Record transactions to build velocity
      :ok = Risk.record_transaction(user.id, 1_000_000)

      score_after = Risk.calculate_risk_score(user.id, 100_000, :merchant)

      assert score_after > score_before
    end

    test "score is capped at 1.0" do
      user = create_user()

      # Create high-risk scenario
      :ok = Risk.record_transaction(user.id, 1_800_000)  # High velocity

      score = Risk.calculate_risk_score(user.id, 400_000, :cross_border, new_device: true)
      assert score <= 1.0
    end
  end

  # ============================================================================
  # VelocityWindow Schema Tests
  # ============================================================================

  describe "VelocityWindow.window_key/2" do
    test "generates correct daily key" do
      date = ~D[2024-12-24]
      assert VelocityWindow.window_key(:daily, date) == "2024-12-24"
    end

    test "generates correct weekly key" do
      date = ~D[2024-12-24]
      assert VelocityWindow.window_key(:weekly, date) == "2024-W52"
    end

    test "generates correct monthly key" do
      date = ~D[2024-12-24]
      assert VelocityWindow.window_key(:monthly, date) == "2024-12"
    end

    test "handles DateTime input" do
      datetime = ~U[2024-12-24 10:30:00Z]
      assert VelocityWindow.window_key(:daily, datetime) == "2024-12-24"
    end
  end

  # ============================================================================
  # Limit Schema Tests
  # ============================================================================

  describe "Limit.effective_limit/2" do
    test "returns base limit with 1.0 multiplier" do
      user = create_user()
      {:ok, limits} = Risk.get_or_create_limits(user.id)

      assert Limit.effective_limit(limits, :daily_limit) == 2_000_000
    end

    test "applies multiplier to limit" do
      user = create_user()
      {:ok, limits} = Risk.get_or_create_limits(user.id)
      {:ok, limits} = Risk.apply_override(limits, Decimal.new("1.5"), "Test")

      assert Limit.effective_limit(limits, :daily_limit) == 3_000_000
    end
  end

  describe "BlockedEntity.expires_in/2" do
    test "calculates expiration for hours" do
      expires = BlockedEntity.expires_in(24, :hours)
      diff = DateTime.diff(expires, DateTime.utc_now(), :second)
      assert_in_delta diff, 24 * 3600, 2
    end

    test "calculates expiration for days" do
      expires = BlockedEntity.expires_in(7, :days)
      diff = DateTime.diff(expires, DateTime.utc_now(), :second)
      assert_in_delta diff, 7 * 86400, 2
    end

    test "calculates expiration for weeks" do
      expires = BlockedEntity.expires_in(2, :weeks)
      diff = DateTime.diff(expires, DateTime.utc_now(), :second)
      assert_in_delta diff, 2 * 604_800, 2
    end
  end
end
