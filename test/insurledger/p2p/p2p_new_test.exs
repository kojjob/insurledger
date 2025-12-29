defmodule InsurLedger.P2P.NewModuleTest do
  @moduledoc """
  Tests for the new decoupled P2P module.

  This tests the intent-based P2P transfer flow with:
  - Profiles with QR codes
  - Transfer intents (pending → confirmed/cancelled/failed)
  - Transfers linked to intents
  """
  use InsurLedger.DataCase, async: false

  alias InsurLedger.P2P
  alias InsurLedger.P2P.QR
  alias InsurLedger.Accounts

  # Helper to create actual user records (required for Risk.Limit foreign key)
  defp create_user(phone_suffix \\ nil) do
    suffix = phone_suffix || (:rand.uniform(999_999) |> Integer.to_string() |> String.pad_leading(6, "0"))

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

  # ============================================================================
  # Profile Tests
  # ============================================================================

  describe "get_or_create_profile/1" do
    test "creates a new profile for a user" do
      user_id = Ecto.UUID.generate()

      assert {:ok, profile} = P2P.get_or_create_profile(user_id)
      assert profile.user_id == user_id
      assert is_binary(profile.public_id)
      assert profile.qr_version == 1
    end

    test "returns existing profile on subsequent calls" do
      user_id = Ecto.UUID.generate()

      {:ok, profile1} = P2P.get_or_create_profile(user_id)
      {:ok, profile2} = P2P.get_or_create_profile(user_id)

      assert profile1.id == profile2.id
      assert profile1.public_id == profile2.public_id
    end

    test "generates unique public_id for each user" do
      {:ok, profile1} = P2P.get_or_create_profile(Ecto.UUID.generate())
      {:ok, profile2} = P2P.get_or_create_profile(Ecto.UUID.generate())

      assert profile1.public_id != profile2.public_id
    end
  end

  describe "get_profile_by_public_id/1" do
    test "returns profile when found" do
      user_id = Ecto.UUID.generate()
      {:ok, created} = P2P.get_or_create_profile(user_id)

      found = P2P.get_profile_by_public_id(created.public_id)
      assert found.id == created.id
    end

    test "returns nil for unknown public_id" do
      assert P2P.get_profile_by_public_id(Ecto.UUID.generate()) == nil
    end
  end

  describe "update_profile/2" do
    test "updates handle and display_name" do
      {:ok, profile} = P2P.get_or_create_profile(Ecto.UUID.generate())

      assert {:ok, updated} = P2P.update_profile(profile, %{
        handle: "testuser",
        display_name: "Test User"
      })

      assert updated.handle == "testuser"
      assert updated.display_name == "Test User"
    end

    test "validates handle format" do
      {:ok, profile} = P2P.get_or_create_profile(Ecto.UUID.generate())

      # Too short
      assert {:error, changeset} = P2P.update_profile(profile, %{handle: "ab"})
      assert "must be 3-20 lowercase alphanumeric or underscore" in errors_on(changeset).handle

      # Invalid characters
      assert {:error, changeset} = P2P.update_profile(profile, %{handle: "Test-User!"})
      assert "must be 3-20 lowercase alphanumeric or underscore" in errors_on(changeset).handle
    end
  end

  describe "regenerate_qr/1" do
    test "increments qr_version" do
      {:ok, profile} = P2P.get_or_create_profile(Ecto.UUID.generate())
      assert profile.qr_version == 1

      {:ok, updated} = P2P.regenerate_qr(profile)
      assert updated.qr_version == 2
    end
  end

  # ============================================================================
  # QR Encoding Tests
  # ============================================================================

  describe "QR.encode_static/1" do
    test "encodes profile into static QR payload" do
      {:ok, profile} = P2P.get_or_create_profile(Ecto.UUID.generate())

      payload = QR.encode_static(profile)
      assert is_binary(payload)

      {:ok, decoded} = QR.decode(payload)
      assert decoded["t"] == "p2p"
      assert decoded["v"] == "static"
      assert decoded["p"] == profile.public_id
    end
  end

  describe "QR.encode_dynamic/2" do
    test "encodes profile with amount into dynamic QR payload" do
      {:ok, profile} = P2P.get_or_create_profile(Ecto.UUID.generate())

      payload = QR.encode_dynamic(profile, 5000)
      assert is_binary(payload)

      {:ok, decoded} = QR.decode(payload)
      assert decoded["t"] == "p2p"
      assert decoded["v"] == "dynamic"
      assert decoded["p"] == profile.public_id
      assert decoded["a"] == 5000
      assert is_binary(decoded["s"])
    end

    test "signature validates with correct profile" do
      {:ok, profile} = P2P.get_or_create_profile(Ecto.UUID.generate())

      payload = QR.encode_dynamic(profile, 5000)
      assert {:ok, _decoded} = QR.decode_and_verify(payload, profile)
    end

    test "signature fails with different qr_version" do
      {:ok, profile} = P2P.get_or_create_profile(Ecto.UUID.generate())
      payload = QR.encode_dynamic(profile, 5000)

      # Simulate QR regeneration
      {:ok, updated_profile} = P2P.regenerate_qr(profile)

      # Old QR should now be invalid
      assert {:error, :invalid_signature} = QR.decode_and_verify(payload, updated_profile)
    end
  end

  describe "QR.decode/1" do
    test "rejects invalid base64" do
      assert {:error, :invalid_encoding} = QR.decode("not-valid-base64!!!")
    end

    test "rejects invalid JSON" do
      payload = Base.url_encode64("not-json", padding: false)
      assert {:error, :invalid_json} = QR.decode(payload)
    end

    test "rejects malformed payload" do
      payload = Base.url_encode64(~s({"invalid": true}), padding: false)
      assert {:error, :invalid_payload} = QR.decode(payload)
    end
  end

  # ============================================================================
  # Intent Tests
  # ============================================================================

  describe "create_intent/1" do
    setup do
      # Create actual user records (required for Risk.Limit foreign key)
      sender = create_user()
      receiver = create_user()

      {:ok, sender_profile} = P2P.get_or_create_profile(sender.id)
      {:ok, receiver_profile} = P2P.get_or_create_profile(receiver.id)

      {:ok,
        sender_id: sender_profile.user_id,
        receiver_id: receiver_profile.user_id
      }
    end

    test "creates an initiated intent", %{sender_id: sender_id, receiver_id: receiver_id} do
      attrs = %{
        from_user_id: sender_id,
        to_user_id: receiver_id,
        amount_cents: 5000,
        currency: "GHS",
        idempotency_key: "test-#{System.unique_integer()}"
      }

      assert {:ok, intent} = P2P.create_intent(attrs)
      assert intent.status == "initiated"
      assert intent.from_user_id == sender_id
      assert intent.to_user_id == receiver_id
      assert intent.amount_cents == 5000
    end

    test "returns existing intent for same idempotency_key", %{sender_id: sender_id, receiver_id: receiver_id} do
      idempotency_key = "idempotent-#{System.unique_integer()}"

      attrs = %{
        from_user_id: sender_id,
        to_user_id: receiver_id,
        amount_cents: 5000,
        currency: "GHS",
        idempotency_key: idempotency_key
      }

      {:ok, intent1} = P2P.create_intent(attrs)
      {:ok, intent2} = P2P.create_intent(attrs)

      assert intent1.id == intent2.id
    end

    test "validates cannot send to self", %{sender_id: sender_id} do
      attrs = %{
        from_user_id: sender_id,
        to_user_id: sender_id,
        amount_cents: 5000,
        currency: "GHS",
        idempotency_key: "self-#{System.unique_integer()}"
      }

      assert {:error, changeset} = P2P.create_intent(attrs)
      assert "cannot transfer to yourself" in errors_on(changeset).to_user_id
    end
  end

  describe "create_intent_from_qr/3" do
    setup do
      sender = create_user()
      receiver = create_user()
      {:ok, sender_profile} = P2P.get_or_create_profile(sender.id)
      {:ok, receiver_profile} = P2P.get_or_create_profile(receiver.id)

      {:ok, sender_profile: sender_profile, receiver_profile: receiver_profile}
    end

    test "creates intent from static QR", %{sender_profile: sender_profile, receiver_profile: receiver_profile} do
      qr_payload = QR.encode_static(receiver_profile)

      opts = %{
        amount: 5000,
        currency: "GHS",
        idempotency_key: "qr-static-#{System.unique_integer()}"
      }

      assert {:ok, intent} = P2P.create_intent_from_qr(sender_profile.user_id, qr_payload, opts)
      assert intent.to_user_id == receiver_profile.user_id
      assert intent.amount_cents == 5000
    end

    test "creates intent from dynamic QR (uses QR amount)", %{sender_profile: sender_profile, receiver_profile: receiver_profile} do
      qr_payload = QR.encode_dynamic(receiver_profile, 7500)

      opts = %{
        currency: "GHS",
        idempotency_key: "qr-dynamic-#{System.unique_integer()}"
      }

      # Amount not provided - should use QR amount
      assert {:ok, intent} = P2P.create_intent_from_qr(sender_profile.user_id, qr_payload, opts)
      assert intent.amount_cents == 7500
    end

    test "rejects static QR without amount", %{sender_profile: sender_profile, receiver_profile: receiver_profile} do
      qr_payload = QR.encode_static(receiver_profile)

      opts = %{
        currency: "GHS",
        idempotency_key: "qr-no-amount-#{System.unique_integer()}"
      }

      assert {:error, :amount_required} = P2P.create_intent_from_qr(sender_profile.user_id, qr_payload, opts)
    end
  end

  describe "get_intent/2" do
    test "returns intent for authorized user" do
      sender = create_user()
      receiver = create_user()
      {:ok, sender_profile} = P2P.get_or_create_profile(sender.id)
      {:ok, receiver_profile} = P2P.get_or_create_profile(receiver.id)

      {:ok, intent} = P2P.create_intent(%{
        from_user_id: sender_profile.user_id,
        to_user_id: receiver_profile.user_id,
        amount_cents: 5000,
        currency: "GHS",
        idempotency_key: "get-#{System.unique_integer()}"
      })

      # Sender can view
      assert P2P.get_intent(intent.id, sender_profile.user_id) != nil

      # Receiver can view
      assert P2P.get_intent(intent.id, receiver_profile.user_id) != nil
    end

    test "returns nil for unauthorized user" do
      sender = create_user()
      receiver = create_user()
      {:ok, sender_profile} = P2P.get_or_create_profile(sender.id)
      {:ok, receiver_profile} = P2P.get_or_create_profile(receiver.id)
      other_user_id = Ecto.UUID.generate()  # This is fine - just checking auth, not creating intents for this user

      {:ok, intent} = P2P.create_intent(%{
        from_user_id: sender_profile.user_id,
        to_user_id: receiver_profile.user_id,
        amount_cents: 5000,
        currency: "GHS",
        idempotency_key: "unauth-#{System.unique_integer()}"
      })

      assert P2P.get_intent(intent.id, other_user_id) == nil
    end
  end

  describe "cancel_intent/2" do
    test "cancels an initiated intent" do
      sender = create_user()
      receiver = create_user()
      {:ok, sender_profile} = P2P.get_or_create_profile(sender.id)
      {:ok, receiver_profile} = P2P.get_or_create_profile(receiver.id)

      {:ok, intent} = P2P.create_intent(%{
        from_user_id: sender_profile.user_id,
        to_user_id: receiver_profile.user_id,
        amount_cents: 5000,
        currency: "GHS",
        idempotency_key: "cancel-#{System.unique_integer()}"
      })

      assert {:ok, canceled} = P2P.cancel_intent(intent.id, sender_profile.user_id)
      assert canceled.status == "canceled"
    end

    test "only sender can cancel" do
      sender = create_user()
      receiver = create_user()
      {:ok, sender_profile} = P2P.get_or_create_profile(sender.id)
      {:ok, receiver_profile} = P2P.get_or_create_profile(receiver.id)

      {:ok, intent} = P2P.create_intent(%{
        from_user_id: sender_profile.user_id,
        to_user_id: receiver_profile.user_id,
        amount_cents: 5000,
        currency: "GHS",
        idempotency_key: "cancel-auth-#{System.unique_integer()}"
      })

      # Receiver cannot cancel
      assert {:error, :not_authorized} = P2P.cancel_intent(intent.id, receiver_profile.user_id)
    end
  end

  describe "list_pending_intents/2" do
    test "returns pending intents for user" do
      sender = create_user()
      receiver = create_user()
      {:ok, sender_profile} = P2P.get_or_create_profile(sender.id)
      {:ok, receiver_profile} = P2P.get_or_create_profile(receiver.id)

      # Create 3 intents
      for i <- 1..3 do
        P2P.create_intent(%{
          from_user_id: sender_profile.user_id,
          to_user_id: receiver_profile.user_id,
          amount_cents: 1000 * i,
          currency: "GHS",
          idempotency_key: "list-#{i}-#{System.unique_integer()}"
        })
      end

      intents = P2P.list_pending_intents(sender_profile.user_id)
      assert length(intents) >= 3
    end
  end

  # ============================================================================
  # Transfer History Tests
  # ============================================================================

  describe "list_transfers/2" do
    test "returns empty list when no transfers" do
      user_id = Ecto.UUID.generate()
      assert P2P.list_transfers(user_id) == []
    end
  end

end
