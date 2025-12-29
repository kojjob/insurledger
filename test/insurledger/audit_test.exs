defmodule InsurLedger.AuditTest do
  @moduledoc """
  Tests for the Audit context.
  """
  use InsurLedger.DataCase, async: true

  alias InsurLedger.Audit
  alias InsurLedger.Audit.Log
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
  # Audit Log Creation Tests
  # ============================================================================

  describe "log/6" do
    test "creates a successful audit log entry" do
      user = create_user()

      assert {:ok, log} =
               Audit.log(:user, user.id, "payment.initiated", "payment", Ecto.UUID.generate(),
                 result: :success,
                 metadata: %{amount: 5000, currency: "GHS"},
                 ip: "192.168.1.1"
               )

      assert log.actor_type == "user"
      assert log.actor_id == user.id
      assert log.action == "payment.initiated"
      assert log.resource_type == "payment"
      assert log.result == "success"
      # Atom keys from input are preserved in the returned struct
      assert log.metadata[:amount] == 5000
      assert log.actor_ip == "192.168.1.1"
    end

    test "creates a failure audit log entry with reason" do
      user = create_user()

      assert {:ok, log} =
               Audit.log(:user, user.id, "payment.failed", "payment", Ecto.UUID.generate(),
                 result: :failure,
                 failure_reason: "Insufficient balance"
               )

      assert log.result == "failure"
      assert log.failure_reason == "Insufficient balance"
    end

    test "creates a blocked audit log entry with risk flags" do
      user = create_user()

      assert {:ok, log} =
               Audit.log(:system, nil, "user.login", "user", user.id,
                 result: :blocked,
                 failure_reason: "Suspicious activity",
                 risk_flags: ["new_device", "unusual_location"],
                 risk_score: 0.85
               )

      assert log.result == "blocked"
      assert log.risk_flags == ["new_device", "unusual_location"]
      assert log.risk_score == 0.85
    end

    test "validates action format uses dot notation" do
      assert {:error, changeset} =
               Audit.log(:user, Ecto.UUID.generate(), "invalid_action", "payment", nil,
                 result: :success
               )

      assert "must use dot notation (e.g., payment.initiated)" in errors_on(changeset).action
    end

    test "validates failure_reason is required when result is failure" do
      assert {:error, changeset} =
               Audit.log(:user, Ecto.UUID.generate(), "payment.failed", "payment", nil,
                 result: :failure
               )

      assert "can't be blank" in errors_on(changeset).failure_reason
    end
  end

  describe "log_success/6" do
    test "creates a success log entry" do
      user = create_user()

      assert {:ok, log} =
               Audit.log_success(:user, user.id, "user.login", "user", user.id,
                 metadata: %{session_started: true}
               )

      assert log.result == "success"
    end
  end

  describe "log_failure/7" do
    test "creates a failure log entry with reason" do
      user = create_user()

      assert {:ok, log} =
               Audit.log_failure(:user, user.id, "payment.failed", "payment", nil, "Card declined")

      assert log.result == "failure"
      assert log.failure_reason == "Card declined"
    end
  end

  describe "log_blocked/7" do
    test "creates a blocked log entry with reason" do
      user = create_user()

      assert {:ok, log} =
               Audit.log_blocked(:system, nil, "user.registration", "user", user.id, "IP blocklisted")

      assert log.result == "blocked"
      assert log.failure_reason == "IP blocklisted"
    end
  end

  # ============================================================================
  # Query Tests
  # ============================================================================

  describe "get_actor_logs/3" do
    test "returns logs for a specific actor" do
      user = create_user()

      {:ok, _} = Audit.log_success(:user, user.id, "user.login", "user", user.id)
      {:ok, _} = Audit.log_success(:user, user.id, "payment.initiated", "payment", Ecto.UUID.generate())
      {:ok, _} = Audit.log_success(:user, Ecto.UUID.generate(), "other.action", "other", nil)

      logs = Audit.get_actor_logs(:user, user.id)

      assert length(logs) == 2
      assert Enum.all?(logs, fn l -> l.actor_id == user.id end)
    end

    test "filters by action prefix" do
      user = create_user()

      {:ok, _} = Audit.log_success(:user, user.id, "payment.initiated", "payment", Ecto.UUID.generate())
      {:ok, _} = Audit.log_success(:user, user.id, "payment.completed", "payment", Ecto.UUID.generate())
      {:ok, _} = Audit.log_success(:user, user.id, "user.login", "user", user.id)

      logs = Audit.get_actor_logs(:user, user.id, action: "payment")

      assert length(logs) == 2
      assert Enum.all?(logs, fn l -> String.starts_with?(l.action, "payment.") end)
    end

    test "respects limit option" do
      user = create_user()

      for _ <- 1..10 do
        {:ok, _} = Audit.log_success(:user, user.id, "user.action", "user", user.id)
      end

      logs = Audit.get_actor_logs(:user, user.id, limit: 5)

      assert length(logs) == 5
    end
  end

  describe "get_resource_logs/3" do
    test "returns logs for a specific resource" do
      payment_id = Ecto.UUID.generate()

      {:ok, _} = Audit.log_success(:user, Ecto.UUID.generate(), "payment.initiated", "payment", payment_id)
      {:ok, _} = Audit.log_success(:system, nil, "payment.processed", "payment", payment_id)
      {:ok, _} = Audit.log_success(:user, Ecto.UUID.generate(), "payment.other", "payment", Ecto.UUID.generate())

      logs = Audit.get_resource_logs("payment", payment_id)

      assert length(logs) == 2
      assert Enum.all?(logs, fn l -> l.resource_id == payment_id end)
    end
  end

  describe "get_recent_failures/3" do
    test "returns recent failure and blocked logs" do
      user = create_user()

      {:ok, _} = Audit.log_success(:user, user.id, "user.login", "user", user.id)
      {:ok, _} = Audit.log_failure(:user, user.id, "payment.failed", "payment", nil, "Error")
      {:ok, _} = Audit.log_blocked(:user, user.id, "user.action", "user", user.id, "Blocked")

      logs = Audit.get_recent_failures(:user, user.id)

      assert length(logs) == 2
      assert Enum.all?(logs, fn l -> l.result in ["failure", "blocked"] end)
    end
  end

  describe "count_by_result/3" do
    test "counts logs by result type" do
      user = create_user()

      {:ok, _} = Audit.log_success(:user, user.id, "user.action", "user", user.id)
      {:ok, _} = Audit.log_success(:user, user.id, "user.action", "user", user.id)
      {:ok, _} = Audit.log_failure(:user, user.id, "payment.failed", "payment", nil, "Error")
      {:ok, _} = Audit.log_blocked(:user, user.id, "user.blocked", "user", user.id, "Reason")

      counts = Audit.count_by_result(:user, user.id)

      assert counts["success"] == 2
      assert counts["failure"] == 1
      assert counts["blocked"] == 1
    end
  end

  describe "get_flagged_logs/2" do
    test "returns logs with specific risk flags" do
      user = create_user()

      {:ok, _} =
        Audit.log(:user, user.id, "user.login", "user", user.id,
          result: :success,
          risk_flags: ["new_device", "suspicious_ip"]
        )

      {:ok, _} =
        Audit.log(:user, user.id, "user.login", "user", user.id,
          result: :success,
          risk_flags: ["unusual_time"]
        )

      {:ok, _} =
        Audit.log(:user, user.id, "user.login", "user", user.id,
          result: :success,
          risk_flags: []
        )

      logs = Audit.get_flagged_logs(["new_device"])

      assert length(logs) == 1
      assert "new_device" in hd(logs).risk_flags
    end
  end

  describe "daily_summary/2" do
    test "returns summary of actions for a day" do
      today = Date.utc_today()

      {:ok, _} = Audit.log_success(:user, Ecto.UUID.generate(), "payment.initiated", "payment", nil)
      {:ok, _} = Audit.log_success(:user, Ecto.UUID.generate(), "payment.initiated", "payment", nil)
      {:ok, _} = Audit.log_failure(:user, Ecto.UUID.generate(), "payment.initiated", "payment", nil, "Error")
      {:ok, _} = Audit.log_success(:user, Ecto.UUID.generate(), "user.login", "user", nil)

      summary = Audit.daily_summary(today)

      assert summary["payment.initiated"]["success"] == 2
      assert summary["payment.initiated"]["failure"] == 1
      assert summary["user.login"]["success"] == 1
    end

    test "filters by action prefix" do
      today = Date.utc_today()

      {:ok, _} = Audit.log_success(:user, Ecto.UUID.generate(), "payment.initiated", "payment", nil)
      {:ok, _} = Audit.log_success(:user, Ecto.UUID.generate(), "user.login", "user", nil)

      summary = Audit.daily_summary(today, action: "payment")

      assert Map.has_key?(summary, "payment.initiated")
      refute Map.has_key?(summary, "user.login")
    end
  end
end
