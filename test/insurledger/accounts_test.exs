defmodule InsurLedger.AccountsTest do
  use InsurLedger.DataCase, async: false

  alias InsurLedger.Accounts
  alias InsurLedger.Accounts.{User, Device, Session}
  alias InsurLedger.Ledger

  describe "users" do
    @valid_phone "+233244123456"
    @valid_pin "1234"

    test "register_user/1 creates a user with wallet" do
      attrs = %{
        phone: @valid_phone,
        pin: @valid_pin,
        pin_confirmation: @valid_pin,
        first_name: "Kwame",
        last_name: "Asante"
      }

      assert {:ok, %User{} = user} = Accounts.register_user(attrs)
      assert user.phone == @valid_phone
      assert user.first_name == "Kwame"
      assert user.last_name == "Asante"
      assert user.status == :pending_verification
      assert is_nil(user.phone_verified_at)
      assert not is_nil(user.pin_hash)
      assert user.pin_hash != @valid_pin  # PIN should be hashed

      # Wallet should be created
      assert not is_nil(user.wallet_account_id)
      {:ok, wallet} = Ledger.get_account_by_code("WALLET:user_#{user.id}")
      assert wallet.account_type == :liability
      assert wallet.balance == 0
    end

    test "register_user/1 validates phone format for Ghana" do
      invalid_phones = [
        "0244123456",           # Missing country code
        "+1234567890",          # Not Ghana code
        "+23324412345",         # Too short
        "+2332441234567890",    # Too long
        "invalid",
        ""
      ]

      for phone <- invalid_phones do
        attrs = %{phone: phone, pin: @valid_pin, pin_confirmation: @valid_pin}
        assert {:error, changeset} = Accounts.register_user(attrs)
        assert "is not a valid Ghana phone number" in errors_on(changeset).phone
      end
    end

    test "register_user/1 validates PIN format" do
      # PIN too short
      attrs = %{phone: @valid_phone, pin: "123", pin_confirmation: "123"}
      assert {:error, changeset} = Accounts.register_user(attrs)
      assert "should be 4 to 6 characters" in errors_on(changeset).pin

      # PIN too long
      attrs = %{phone: @valid_phone, pin: "1234567", pin_confirmation: "1234567"}
      assert {:error, changeset} = Accounts.register_user(attrs)
      assert "should be 4 to 6 characters" in errors_on(changeset).pin

      # PIN must be numeric
      attrs = %{phone: @valid_phone, pin: "12ab", pin_confirmation: "12ab"}
      assert {:error, changeset} = Accounts.register_user(attrs)
      assert "must contain only digits" in errors_on(changeset).pin
    end

    test "register_user/1 requires PIN confirmation match" do
      attrs = %{phone: @valid_phone, pin: "1234", pin_confirmation: "5678"}
      assert {:error, changeset} = Accounts.register_user(attrs)
      assert "does not match confirmation" in errors_on(changeset).pin_confirmation
    end

    test "register_user/1 enforces unique phone" do
      attrs = %{phone: @valid_phone, pin: @valid_pin, pin_confirmation: @valid_pin}
      assert {:ok, _} = Accounts.register_user(attrs)
      assert {:error, changeset} = Accounts.register_user(attrs)
      assert "has already been taken" in errors_on(changeset).phone
    end

    test "get_user!/1 returns user by id" do
      {:ok, user} = Accounts.register_user(%{
        phone: @valid_phone,
        pin: @valid_pin,
        pin_confirmation: @valid_pin
      })

      fetched = Accounts.get_user!(user.id)
      assert fetched.id == user.id
    end

    test "get_user_by_phone/1 returns user by phone" do
      {:ok, user} = Accounts.register_user(%{
        phone: @valid_phone,
        pin: @valid_pin,
        pin_confirmation: @valid_pin
      })

      assert {:ok, fetched} = Accounts.get_user_by_phone(@valid_phone)
      assert fetched.id == user.id
    end

    test "get_user_by_phone/1 returns error for unknown phone" do
      assert {:error, :not_found} = Accounts.get_user_by_phone("+233200000000")
    end

    test "verify_phone/1 marks phone as verified and activates user" do
      {:ok, user} = Accounts.register_user(%{
        phone: @valid_phone,
        pin: @valid_pin,
        pin_confirmation: @valid_pin
      })

      assert user.status == :pending_verification
      assert is_nil(user.phone_verified_at)

      assert {:ok, verified_user} = Accounts.verify_phone(user)
      assert verified_user.status == :active
      assert not is_nil(verified_user.phone_verified_at)
    end

    test "authenticate_by_pin/2 returns user for valid PIN" do
      {:ok, user} = Accounts.register_user(%{
        phone: @valid_phone,
        pin: @valid_pin,
        pin_confirmation: @valid_pin
      })

      assert {:ok, authenticated} = Accounts.authenticate_by_pin(user, @valid_pin)
      assert authenticated.id == user.id
    end

    test "authenticate_by_pin/2 returns error for invalid PIN" do
      {:ok, user} = Accounts.register_user(%{
        phone: @valid_phone,
        pin: @valid_pin,
        pin_confirmation: @valid_pin
      })

      assert {:error, :invalid_pin} = Accounts.authenticate_by_pin(user, "9999")
    end

    test "authenticate_by_pin/2 tracks failed attempts" do
      {:ok, user} = Accounts.register_user(%{
        phone: @valid_phone,
        pin: @valid_pin,
        pin_confirmation: @valid_pin
      })

      # First two failures should work
      assert {:error, :invalid_pin} = Accounts.authenticate_by_pin(user, "9999")
      user = Accounts.get_user!(user.id)
      assert user.pin_attempts == 1

      assert {:error, :invalid_pin} = Accounts.authenticate_by_pin(user, "9999")
      user = Accounts.get_user!(user.id)
      assert user.pin_attempts == 2

      # Third failure should lock the account
      assert {:error, :invalid_pin} = Accounts.authenticate_by_pin(user, "9999")
      user = Accounts.get_user!(user.id)
      assert user.pin_attempts == 3
      assert user.status == :locked
    end

    test "authenticate_by_pin/2 fails for locked user" do
      {:ok, user} = Accounts.register_user(%{
        phone: @valid_phone,
        pin: @valid_pin,
        pin_confirmation: @valid_pin
      })
      {:ok, _} = Accounts.verify_phone(user)

      # Lock the user
      {:ok, locked} = Accounts.lock_user(Accounts.get_user!(user.id), :pin_lockout)

      # Even correct PIN should fail
      assert {:error, :account_locked} = Accounts.authenticate_by_pin(locked, @valid_pin)
    end

    test "authenticate_by_pin/2 resets attempts on success" do
      {:ok, user} = Accounts.register_user(%{
        phone: @valid_phone,
        pin: @valid_pin,
        pin_confirmation: @valid_pin
      })

      # One failed attempt
      {:error, :invalid_pin} = Accounts.authenticate_by_pin(user, "9999")
      user = Accounts.get_user!(user.id)
      assert user.pin_attempts == 1

      # Successful attempt resets
      {:ok, authenticated} = Accounts.authenticate_by_pin(user, @valid_pin)
      assert authenticated.pin_attempts == 0
    end

    test "change_pin/3 updates user PIN" do
      {:ok, user} = Accounts.register_user(%{
        phone: @valid_phone,
        pin: @valid_pin,
        pin_confirmation: @valid_pin
      })

      new_pin = "5678"
      assert {:ok, updated} = Accounts.change_pin(user, @valid_pin, new_pin)
      assert updated.pin_hash != user.pin_hash

      # Old PIN should fail
      assert {:error, :invalid_pin} = Accounts.authenticate_by_pin(updated, @valid_pin)
      # New PIN should work
      assert {:ok, _} = Accounts.authenticate_by_pin(updated, new_pin)
    end

    test "change_pin/3 requires current PIN verification" do
      {:ok, user} = Accounts.register_user(%{
        phone: @valid_phone,
        pin: @valid_pin,
        pin_confirmation: @valid_pin
      })

      assert {:error, :invalid_current_pin} = Accounts.change_pin(user, "wrong", "5678")
    end

    test "suspend_user/2 changes status to suspended" do
      {:ok, user} = Accounts.register_user(%{
        phone: @valid_phone,
        pin: @valid_pin,
        pin_confirmation: @valid_pin
      })
      {:ok, user} = Accounts.verify_phone(user)

      assert {:ok, suspended} = Accounts.suspend_user(user, "fraud_suspected")
      assert suspended.status == :suspended
    end
  end

  describe "devices" do
    setup do
      {:ok, user} = Accounts.register_user(%{
        phone: "+233244123456",
        pin: "1234",
        pin_confirmation: "1234"
      })
      {:ok, user} = Accounts.verify_phone(user)

      %{user: user}
    end

    test "bind_device/2 binds a device to user", %{user: user} do
      device_attrs = %{
        device_id: "device_uuid_123",
        device_name: "iPhone 14 Pro",
        device_type: :ios,
        push_token: "apns_token_abc"
      }

      assert {:ok, %Device{} = device} = Accounts.bind_device(user, device_attrs)
      assert device.user_id == user.id
      assert device.device_id == "device_uuid_123"
      assert device.device_name == "iPhone 14 Pro"
      assert device.device_type == :ios
      assert device.is_primary == true  # First device is primary
      assert device.status == :active
      assert not is_nil(device.bound_at)
    end

    test "bind_device/2 enforces unique device_id per user", %{user: user} do
      device_attrs = %{
        device_id: "unique_device",
        device_name: "Phone",
        device_type: :android
      }

      assert {:ok, _} = Accounts.bind_device(user, device_attrs)
      assert {:error, changeset} = Accounts.bind_device(user, device_attrs)
      assert "has already been registered" in errors_on(changeset).device_id
    end

    test "bind_device/2 sets subsequent devices as non-primary", %{user: user} do
      {:ok, device1} = Accounts.bind_device(user, %{
        device_id: "device_1",
        device_name: "Phone 1",
        device_type: :android
      })

      {:ok, device2} = Accounts.bind_device(user, %{
        device_id: "device_2",
        device_name: "Phone 2",
        device_type: :android
      })

      assert device1.is_primary == true
      assert device2.is_primary == false
    end

    test "set_primary_device/1 changes primary device", %{user: user} do
      {:ok, device1} = Accounts.bind_device(user, %{
        device_id: "device_1",
        device_name: "Phone 1",
        device_type: :android
      })

      {:ok, device2} = Accounts.bind_device(user, %{
        device_id: "device_2",
        device_name: "Phone 2",
        device_type: :android
      })

      assert device1.is_primary == true
      assert device2.is_primary == false

      # Set device2 as primary
      assert {:ok, new_primary} = Accounts.set_primary_device(device2)
      assert new_primary.is_primary == true

      # device1 should no longer be primary
      old_primary = Accounts.get_device!(device1.id)
      assert old_primary.is_primary == false
    end

    test "revoke_device/1 marks device as revoked", %{user: user} do
      {:ok, device} = Accounts.bind_device(user, %{
        device_id: "device_to_revoke",
        device_name: "Phone",
        device_type: :ios
      })

      assert {:ok, revoked} = Accounts.revoke_device(device)
      assert revoked.status == :revoked
    end

    test "get_user_devices/1 returns all devices for user", %{user: user} do
      {:ok, _} = Accounts.bind_device(user, %{device_id: "d1", device_name: "P1", device_type: :ios})
      {:ok, _} = Accounts.bind_device(user, %{device_id: "d2", device_name: "P2", device_type: :android})

      devices = Accounts.get_user_devices(user)
      assert length(devices) == 2
    end

    test "get_primary_device/1 returns primary device", %{user: user} do
      {:ok, primary} = Accounts.bind_device(user, %{
        device_id: "primary_device",
        device_name: "Main Phone",
        device_type: :ios
      })

      {:ok, _secondary} = Accounts.bind_device(user, %{
        device_id: "secondary_device",
        device_name: "Backup Phone",
        device_type: :android
      })

      fetched = Accounts.get_primary_device(user)
      assert fetched.id == primary.id
    end

    test "update_device_last_seen/1 updates last_seen_at", %{user: user} do
      {:ok, device} = Accounts.bind_device(user, %{
        device_id: "tracking_device",
        device_name: "Phone",
        device_type: :ios
      })

      before = device.last_seen_at

      # Small delay to ensure time difference
      Process.sleep(1100)

      {:ok, updated} = Accounts.update_device_last_seen(device)
      assert DateTime.compare(updated.last_seen_at, before) == :gt
    end
  end

  describe "sessions" do
    setup do
      {:ok, user} = Accounts.register_user(%{
        phone: "+233244123456",
        pin: "1234",
        pin_confirmation: "1234"
      })
      {:ok, user} = Accounts.verify_phone(user)

      {:ok, device} = Accounts.bind_device(user, %{
        device_id: "session_device",
        device_name: "Phone",
        device_type: :ios
      })

      %{user: user, device: device}
    end

    test "create_session/2 creates a new session", %{user: user, device: device} do
      assert {:ok, %Session{} = session} = Accounts.create_session(user, device)
      assert session.user_id == user.id
      assert session.device_id == device.id
      assert not is_nil(session.token_jti)
      assert not is_nil(session.expires_at)
      assert is_nil(session.revoked_at)
    end

    test "get_session_by_jti/1 returns session", %{user: user, device: device} do
      {:ok, session} = Accounts.create_session(user, device)

      assert {:ok, fetched} = Accounts.get_session_by_jti(session.token_jti)
      assert fetched.id == session.id
    end

    test "get_session_by_jti/1 returns error for revoked session", %{user: user, device: device} do
      {:ok, session} = Accounts.create_session(user, device)
      {:ok, _} = Accounts.revoke_session(session)

      assert {:error, :session_revoked} = Accounts.get_session_by_jti(session.token_jti)
    end

    test "get_session_by_jti/1 returns error for expired session", %{user: user, device: device} do
      {:ok, session} = Accounts.create_session(user, device, expires_in: -3600)

      assert {:error, :session_expired} = Accounts.get_session_by_jti(session.token_jti)
    end

    test "revoke_session/1 marks session as revoked", %{user: user, device: device} do
      {:ok, session} = Accounts.create_session(user, device)

      assert {:ok, revoked} = Accounts.revoke_session(session)
      assert not is_nil(revoked.revoked_at)
    end

    test "revoke_all_user_sessions/1 revokes all sessions", %{user: user, device: device} do
      {:ok, s1} = Accounts.create_session(user, device)
      {:ok, s2} = Accounts.create_session(user, device)

      assert {:ok, count} = Accounts.revoke_all_user_sessions(user)
      assert count == 2

      assert {:error, :session_revoked} = Accounts.get_session_by_jti(s1.token_jti)
      assert {:error, :session_revoked} = Accounts.get_session_by_jti(s2.token_jti)
    end

    test "revoke_device_sessions/1 revokes sessions for specific device", %{user: user} do
      {:ok, device1} = Accounts.bind_device(user, %{
        device_id: "device_1",
        device_name: "Phone 1",
        device_type: :ios
      })

      {:ok, device2} = Accounts.bind_device(user, %{
        device_id: "device_2",
        device_name: "Phone 2",
        device_type: :android
      })

      {:ok, s1} = Accounts.create_session(user, device1)
      {:ok, s2} = Accounts.create_session(user, device2)

      {:ok, count} = Accounts.revoke_device_sessions(device1)
      assert count == 1

      # device1's session should be revoked
      assert {:error, :session_revoked} = Accounts.get_session_by_jti(s1.token_jti)
      # device2's session should still be valid
      assert {:ok, _} = Accounts.get_session_by_jti(s2.token_jti)
    end
  end

  describe "full authentication flow" do
    test "complete registration, verification, device binding, and login" do
      # 1. Register user
      {:ok, user} = Accounts.register_user(%{
        phone: "+233244999888",
        pin: "5678",
        pin_confirmation: "5678",
        first_name: "Ama",
        last_name: "Mensah"
      })

      assert user.status == :pending_verification

      # 2. Verify phone
      {:ok, user} = Accounts.verify_phone(user)
      assert user.status == :active

      # 3. Bind device
      {:ok, device} = Accounts.bind_device(user, %{
        device_id: "ama_phone_uuid",
        device_name: "Samsung Galaxy S23",
        device_type: :android,
        push_token: "fcm_token_xyz"
      })

      assert device.is_primary == true

      # 4. Authenticate and create session
      {:ok, authenticated} = Accounts.authenticate_by_pin(user, "5678")
      {:ok, session} = Accounts.create_session(authenticated, device)

      # 5. Verify session is valid
      assert {:ok, _} = Accounts.get_session_by_jti(session.token_jti)

      # 6. Check wallet exists and is linked
      {:ok, wallet} = Ledger.get_account_by_code("WALLET:user_#{user.id}")
      assert wallet.id == user.wallet_account_id
    end
  end
end
