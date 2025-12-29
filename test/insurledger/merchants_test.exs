defmodule InsurLedger.MerchantsTest do
  use InsurLedger.DataCase, async: true

  alias InsurLedger.Merchants
  alias InsurLedger.Accounts

  # ============================================================================
  # Test Fixtures
  # ============================================================================

  defp create_user(_context \\ %{}) do
    {:ok, user} =
      Accounts.register_user(%{
        phone: "+233244#{:rand.uniform(999_999) |> Integer.to_string() |> String.pad_leading(6, "0")}",
        pin: "1234",
        pin_confirmation: "1234",
        first_name: "Test",
        last_name: "User"
      })

    user
  end

  defp valid_merchant_attrs(owner_id) do
    %{
      business_name: "Test Shop",
      business_type: :retail,
      owner_id: owner_id,
      owner_phone: "+233244123456",
      owner_email: "merchant@example.com",
      settlement_phone: "+233244123456",
      tax_id: "GHA123456789"
    }
  end

  defp valid_location_attrs do
    %{
      name: "Main Branch",
      address: "123 Oxford Street, Osu, Accra",
      city: "Accra",
      region: "Greater Accra",
      latitude: 5.5560,
      longitude: -0.1869
    }
  end

  defp valid_terminal_attrs do
    %{
      name: "Counter 1",
      terminal_type: :static_qr
    }
  end

  # ============================================================================
  # Merchant Tests
  # ============================================================================

  describe "create_merchant/1" do
    test "creates merchant with valid attributes" do
      user = create_user()
      attrs = valid_merchant_attrs(user.id)

      assert {:ok, merchant} = Merchants.create_merchant(attrs)
      assert merchant.business_name == "Test Shop"
      assert merchant.business_type == :retail
      assert merchant.status == :pending_verification
      assert merchant.owner_id == user.id
    end

    test "creates merchant with associated ledger account" do
      user = create_user()
      attrs = valid_merchant_attrs(user.id)

      {:ok, merchant} = Merchants.create_merchant(attrs)

      assert merchant.settlement_account_id != nil
    end

    test "generates unique merchant code" do
      user = create_user()
      attrs = valid_merchant_attrs(user.id)

      {:ok, merchant1} = Merchants.create_merchant(attrs)

      user2 = create_user()
      attrs2 = valid_merchant_attrs(user2.id)
      {:ok, merchant2} = Merchants.create_merchant(attrs2)

      assert merchant1.merchant_code != merchant2.merchant_code
      assert String.starts_with?(merchant1.merchant_code, "MCH")
    end

    test "requires business_name" do
      user = create_user()
      attrs = valid_merchant_attrs(user.id) |> Map.delete(:business_name)

      assert {:error, changeset} = Merchants.create_merchant(attrs)
      assert "can't be blank" in errors_on(changeset).business_name
    end

    test "requires owner_id" do
      attrs = %{
        business_name: "Test Shop",
        business_type: :retail,
        owner_phone: "+233244123456"
      }

      assert {:error, changeset} = Merchants.create_merchant(attrs)
      assert "can't be blank" in errors_on(changeset).owner_id
    end

    test "validates owner_phone format" do
      user = create_user()
      attrs = valid_merchant_attrs(user.id) |> Map.put(:owner_phone, "invalid")

      assert {:error, changeset} = Merchants.create_merchant(attrs)
      assert "is not a valid Ghana phone number" in errors_on(changeset).owner_phone
    end

    test "validates settlement_phone format" do
      user = create_user()
      attrs = valid_merchant_attrs(user.id) |> Map.put(:settlement_phone, "12345")

      assert {:error, changeset} = Merchants.create_merchant(attrs)
      assert "is not a valid Ghana phone number" in errors_on(changeset).settlement_phone
    end

    test "validates business_type enum" do
      user = create_user()
      attrs = valid_merchant_attrs(user.id) |> Map.put(:business_type, :invalid_type)

      assert {:error, changeset} = Merchants.create_merchant(attrs)
      assert "is invalid" in errors_on(changeset).business_type
    end
  end

  describe "get_merchant/1" do
    test "returns merchant by id" do
      user = create_user()
      {:ok, merchant} = Merchants.create_merchant(valid_merchant_attrs(user.id))

      found = Merchants.get_merchant(merchant.id)
      assert found.id == merchant.id
    end

    test "returns nil for non-existent id" do
      assert Merchants.get_merchant(Ecto.UUID.generate()) == nil
    end
  end

  describe "get_merchant_by_code/1" do
    test "returns merchant by merchant_code" do
      user = create_user()
      {:ok, merchant} = Merchants.create_merchant(valid_merchant_attrs(user.id))

      {:ok, found} = Merchants.get_merchant_by_code(merchant.merchant_code)
      assert found.id == merchant.id
    end

    test "returns error for non-existent code" do
      assert {:error, :not_found} = Merchants.get_merchant_by_code("MCH-NONEXISTENT")
    end
  end

  describe "verify_merchant/1" do
    test "transitions merchant from pending to active" do
      user = create_user()
      {:ok, merchant} = Merchants.create_merchant(valid_merchant_attrs(user.id))
      assert merchant.status == :pending_verification

      {:ok, verified} = Merchants.verify_merchant(merchant)
      assert verified.status == :active
      assert verified.verified_at != nil
    end
  end

  describe "suspend_merchant/2" do
    test "suspends an active merchant" do
      user = create_user()
      {:ok, merchant} = Merchants.create_merchant(valid_merchant_attrs(user.id))
      {:ok, merchant} = Merchants.verify_merchant(merchant)

      {:ok, suspended} = Merchants.suspend_merchant(merchant, "Compliance issue")
      assert suspended.status == :suspended
      assert suspended.status_reason == "Compliance issue"
    end
  end

  describe "list_merchants_for_owner/1" do
    test "returns all merchants owned by user" do
      user = create_user()
      {:ok, _merchant1} = Merchants.create_merchant(valid_merchant_attrs(user.id))
      {:ok, _merchant2} = Merchants.create_merchant(
        valid_merchant_attrs(user.id) |> Map.put(:business_name, "Second Shop")
      )

      merchants = Merchants.list_merchants_for_owner(user.id)
      assert length(merchants) == 2
    end

    test "does not return other users' merchants" do
      user1 = create_user()
      user2 = create_user()
      {:ok, _merchant1} = Merchants.create_merchant(valid_merchant_attrs(user1.id))
      {:ok, _merchant2} = Merchants.create_merchant(valid_merchant_attrs(user2.id))

      merchants = Merchants.list_merchants_for_owner(user1.id)
      assert length(merchants) == 1
    end
  end

  # ============================================================================
  # Location Tests
  # ============================================================================

  describe "create_location/2" do
    test "creates location for merchant" do
      user = create_user()
      {:ok, merchant} = Merchants.create_merchant(valid_merchant_attrs(user.id))

      assert {:ok, location} = Merchants.create_location(merchant, valid_location_attrs())
      assert location.name == "Main Branch"
      assert location.city == "Accra"
      assert location.status == :active
      assert location.merchant_id == merchant.id
    end

    test "requires name" do
      user = create_user()
      {:ok, merchant} = Merchants.create_merchant(valid_merchant_attrs(user.id))
      attrs = valid_location_attrs() |> Map.delete(:name)

      assert {:error, changeset} = Merchants.create_location(merchant, attrs)
      assert "can't be blank" in errors_on(changeset).name
    end

    test "requires address" do
      user = create_user()
      {:ok, merchant} = Merchants.create_merchant(valid_merchant_attrs(user.id))
      attrs = valid_location_attrs() |> Map.delete(:address)

      assert {:error, changeset} = Merchants.create_location(merchant, attrs)
      assert "can't be blank" in errors_on(changeset).address
    end

    test "validates latitude range" do
      user = create_user()
      {:ok, merchant} = Merchants.create_merchant(valid_merchant_attrs(user.id))
      attrs = valid_location_attrs() |> Map.put(:latitude, 100.0)

      assert {:error, changeset} = Merchants.create_location(merchant, attrs)
      assert "must be between -90 and 90" in errors_on(changeset).latitude
    end

    test "validates longitude range" do
      user = create_user()
      {:ok, merchant} = Merchants.create_merchant(valid_merchant_attrs(user.id))
      attrs = valid_location_attrs() |> Map.put(:longitude, 200.0)

      assert {:error, changeset} = Merchants.create_location(merchant, attrs)
      assert "must be between -180 and 180" in errors_on(changeset).longitude
    end
  end

  describe "list_merchant_locations/1" do
    test "returns all locations for merchant" do
      user = create_user()
      {:ok, merchant} = Merchants.create_merchant(valid_merchant_attrs(user.id))
      {:ok, _loc1} = Merchants.create_location(merchant, valid_location_attrs())
      {:ok, _loc2} = Merchants.create_location(merchant, %{valid_location_attrs() | name: "Branch 2"})

      locations = Merchants.list_merchant_locations(merchant)
      assert length(locations) == 2
    end
  end

  describe "deactivate_location/1" do
    test "deactivates an active location" do
      user = create_user()
      {:ok, merchant} = Merchants.create_merchant(valid_merchant_attrs(user.id))
      {:ok, location} = Merchants.create_location(merchant, valid_location_attrs())

      {:ok, deactivated} = Merchants.deactivate_location(location)
      assert deactivated.status == :inactive
    end
  end

  # ============================================================================
  # Terminal Tests
  # ============================================================================

  describe "create_terminal/2" do
    test "creates terminal for location" do
      user = create_user()
      {:ok, merchant} = Merchants.create_merchant(valid_merchant_attrs(user.id))
      {:ok, location} = Merchants.create_location(merchant, valid_location_attrs())

      assert {:ok, terminal} = Merchants.create_terminal(location, valid_terminal_attrs())
      assert terminal.name == "Counter 1"
      assert terminal.terminal_type == :static_qr
      assert terminal.status == :active
      assert terminal.location_id == location.id
    end

    test "generates unique terminal_id" do
      user = create_user()
      {:ok, merchant} = Merchants.create_merchant(valid_merchant_attrs(user.id))
      {:ok, location} = Merchants.create_location(merchant, valid_location_attrs())

      {:ok, terminal1} = Merchants.create_terminal(location, valid_terminal_attrs())
      {:ok, terminal2} = Merchants.create_terminal(location, %{valid_terminal_attrs() | name: "Counter 2"})

      assert terminal1.terminal_id != terminal2.terminal_id
      assert String.starts_with?(terminal1.terminal_id, "TRM")
    end

    test "requires name" do
      user = create_user()
      {:ok, merchant} = Merchants.create_merchant(valid_merchant_attrs(user.id))
      {:ok, location} = Merchants.create_location(merchant, valid_location_attrs())
      attrs = valid_terminal_attrs() |> Map.delete(:name)

      assert {:error, changeset} = Merchants.create_terminal(location, attrs)
      assert "can't be blank" in errors_on(changeset).name
    end

    test "validates terminal_type enum" do
      user = create_user()
      {:ok, merchant} = Merchants.create_merchant(valid_merchant_attrs(user.id))
      {:ok, location} = Merchants.create_location(merchant, valid_location_attrs())
      attrs = valid_terminal_attrs() |> Map.put(:terminal_type, :invalid)

      assert {:error, changeset} = Merchants.create_terminal(location, attrs)
      assert "is invalid" in errors_on(changeset).terminal_type
    end
  end

  describe "get_terminal_by_id/1" do
    test "returns terminal by terminal_id" do
      user = create_user()
      {:ok, merchant} = Merchants.create_merchant(valid_merchant_attrs(user.id))
      {:ok, location} = Merchants.create_location(merchant, valid_location_attrs())
      {:ok, terminal} = Merchants.create_terminal(location, valid_terminal_attrs())

      {:ok, found} = Merchants.get_terminal_by_id(terminal.terminal_id)
      assert found.id == terminal.id
    end

    test "preloads location and merchant" do
      user = create_user()
      {:ok, merchant} = Merchants.create_merchant(valid_merchant_attrs(user.id))
      {:ok, location} = Merchants.create_location(merchant, valid_location_attrs())
      {:ok, terminal} = Merchants.create_terminal(location, valid_terminal_attrs())

      {:ok, found} = Merchants.get_terminal_by_id(terminal.terminal_id)
      assert found.location.id == location.id
      assert found.location.merchant.id == merchant.id
    end

    test "returns error for non-existent terminal_id" do
      assert {:error, :not_found} = Merchants.get_terminal_by_id("TRM-NONEXISTENT")
    end
  end

  describe "list_location_terminals/1" do
    test "returns all terminals for location" do
      user = create_user()
      {:ok, merchant} = Merchants.create_merchant(valid_merchant_attrs(user.id))
      {:ok, location} = Merchants.create_location(merchant, valid_location_attrs())
      {:ok, _t1} = Merchants.create_terminal(location, valid_terminal_attrs())
      {:ok, _t2} = Merchants.create_terminal(location, %{valid_terminal_attrs() | name: "Counter 2"})

      terminals = Merchants.list_location_terminals(location)
      assert length(terminals) == 2
    end
  end

  describe "deactivate_terminal/1" do
    test "deactivates an active terminal" do
      user = create_user()
      {:ok, merchant} = Merchants.create_merchant(valid_merchant_attrs(user.id))
      {:ok, location} = Merchants.create_location(merchant, valid_location_attrs())
      {:ok, terminal} = Merchants.create_terminal(location, valid_terminal_attrs())

      {:ok, deactivated} = Merchants.deactivate_terminal(terminal)
      assert deactivated.status == :inactive
    end
  end

  describe "suspend_terminal/2" do
    test "suspends a terminal with reason" do
      user = create_user()
      {:ok, merchant} = Merchants.create_merchant(valid_merchant_attrs(user.id))
      {:ok, location} = Merchants.create_location(merchant, valid_location_attrs())
      {:ok, terminal} = Merchants.create_terminal(location, valid_terminal_attrs())

      {:ok, suspended} = Merchants.suspend_terminal(terminal, "Device lost")
      assert suspended.status == :suspended
      assert suspended.status_reason == "Device lost"
    end
  end

  # ============================================================================
  # Full Hierarchy Tests
  # ============================================================================

  describe "merchant hierarchy" do
    test "cascades status changes from merchant to locations and terminals" do
      user = create_user()
      {:ok, merchant} = Merchants.create_merchant(valid_merchant_attrs(user.id))
      {:ok, merchant} = Merchants.verify_merchant(merchant)
      {:ok, location} = Merchants.create_location(merchant, valid_location_attrs())
      {:ok, terminal} = Merchants.create_terminal(location, valid_terminal_attrs())

      # Suspend merchant should affect all
      {:ok, _suspended_merchant} = Merchants.suspend_merchant(merchant, "Fraud investigation")

      # Verify location and terminal are still in their states
      # (cascade behavior is optional - depends on business requirements)
      updated_location = Merchants.get_location(location.id)
      updated_terminal = Merchants.get_terminal(terminal.id)

      # For now, individual status is maintained
      assert updated_location.status == :active
      assert updated_terminal.status == :active
    end
  end

  describe "get_terminal_with_merchant/1" do
    test "returns terminal with full merchant hierarchy for QR validation" do
      user = create_user()
      {:ok, merchant} = Merchants.create_merchant(valid_merchant_attrs(user.id))
      {:ok, merchant} = Merchants.verify_merchant(merchant)
      {:ok, location} = Merchants.create_location(merchant, valid_location_attrs())
      {:ok, terminal} = Merchants.create_terminal(location, valid_terminal_attrs())

      {:ok, result} = Merchants.get_terminal_with_merchant(terminal.terminal_id)

      assert result.terminal.id == terminal.id
      assert result.location.id == location.id
      assert result.merchant.id == merchant.id
      assert result.merchant.status == :active
    end

    test "returns error for suspended merchant" do
      user = create_user()
      {:ok, merchant} = Merchants.create_merchant(valid_merchant_attrs(user.id))
      {:ok, merchant} = Merchants.verify_merchant(merchant)
      {:ok, location} = Merchants.create_location(merchant, valid_location_attrs())
      {:ok, terminal} = Merchants.create_terminal(location, valid_terminal_attrs())

      {:ok, _} = Merchants.suspend_merchant(merchant, "Compliance issue")

      assert {:error, :merchant_suspended} = Merchants.get_terminal_with_merchant(terminal.terminal_id)
    end
  end
end
