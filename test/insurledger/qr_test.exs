defmodule InsurLedger.QRTest do
  use InsurLedger.DataCase, async: true

  alias InsurLedger.QR
  alias InsurLedger.Merchants
  alias InsurLedger.Accounts

  # ============================================================================
  # Test Fixtures
  # ============================================================================

  defp create_user do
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

  defp create_merchant_with_terminal do
    user = create_user()

    {:ok, merchant} =
      Merchants.create_merchant(%{
        business_name: "Test Shop",
        business_type: :retail,
        owner_id: user.id,
        owner_phone: "+233244123456",
        settlement_phone: "+233244123456"
      })

    {:ok, merchant} = Merchants.verify_merchant(merchant)

    {:ok, location} =
      Merchants.create_location(merchant, %{
        name: "Main Branch",
        address: "123 Oxford Street, Osu, Accra",
        city: "Accra",
        region: "Greater Accra"
      })

    {:ok, terminal} =
      Merchants.create_terminal(location, %{
        name: "Counter 1",
        terminal_type: :static_qr
      })

    %{user: user, merchant: merchant, location: location, terminal: terminal}
  end

  # ============================================================================
  # Static QR Generation Tests
  # ============================================================================

  describe "generate_static_qr/1" do
    test "generates a static QR payload for a terminal" do
      %{terminal: terminal} = create_merchant_with_terminal()

      assert {:ok, qr_data} = QR.generate_static_qr(terminal.terminal_id)
      assert is_binary(qr_data.payload)
      assert qr_data.type == :static
      assert qr_data.terminal_id == terminal.terminal_id
    end

    test "includes merchant and terminal info in payload" do
      %{terminal: terminal, merchant: merchant} = create_merchant_with_terminal()

      {:ok, qr_data} = QR.generate_static_qr(terminal.terminal_id)

      # Payload should be parseable
      assert {:ok, parsed} = QR.parse_payload(qr_data.payload)
      assert parsed.terminal_id == terminal.terminal_id
      assert parsed.merchant_code == merchant.merchant_code
    end

    test "returns error for non-existent terminal" do
      assert {:error, :terminal_not_found} = QR.generate_static_qr("TRM-NONEXISTENT")
    end

    test "returns error for inactive terminal" do
      %{terminal: terminal} = create_merchant_with_terminal()
      {:ok, _} = Merchants.deactivate_terminal(terminal)

      assert {:error, :terminal_inactive} = QR.generate_static_qr(terminal.terminal_id)
    end

    test "returns error for suspended merchant" do
      %{terminal: terminal, merchant: merchant} = create_merchant_with_terminal()
      {:ok, _} = Merchants.suspend_merchant(merchant, "Test suspension")

      assert {:error, :merchant_suspended} = QR.generate_static_qr(terminal.terminal_id)
    end
  end

  # ============================================================================
  # Dynamic QR Generation Tests
  # ============================================================================

  describe "generate_dynamic_qr/2" do
    test "generates a dynamic QR payload with amount" do
      %{terminal: terminal} = create_merchant_with_terminal()

      assert {:ok, qr_data} = QR.generate_dynamic_qr(terminal.terminal_id, %{
        amount: Decimal.new("50.00"),
        reference: "ORDER-001"
      })

      assert qr_data.type == :dynamic
      assert qr_data.amount == Decimal.new("50.00")
      assert qr_data.reference == "ORDER-001"
      assert is_binary(qr_data.payload)
    end

    test "includes expiration timestamp for dynamic QR" do
      %{terminal: terminal} = create_merchant_with_terminal()

      {:ok, qr_data} = QR.generate_dynamic_qr(terminal.terminal_id, %{
        amount: Decimal.new("100.00")
      })

      assert qr_data.expires_at != nil
      assert DateTime.compare(qr_data.expires_at, DateTime.utc_now()) == :gt
    end

    test "validates amount is positive" do
      %{terminal: terminal} = create_merchant_with_terminal()

      assert {:error, changeset} = QR.generate_dynamic_qr(terminal.terminal_id, %{
        amount: Decimal.new("-10.00")
      })

      assert "must be greater than 0" in errors_on(changeset).amount
    end

    test "validates amount is not zero" do
      %{terminal: terminal} = create_merchant_with_terminal()

      assert {:error, changeset} = QR.generate_dynamic_qr(terminal.terminal_id, %{
        amount: Decimal.new("0.00")
      })

      assert "must be greater than 0" in errors_on(changeset).amount
    end

    test "validates maximum amount" do
      %{terminal: terminal} = create_merchant_with_terminal()

      # Maximum single transaction: 10,000 GHS
      assert {:error, changeset} = QR.generate_dynamic_qr(terminal.terminal_id, %{
        amount: Decimal.new("15000.00")
      })

      assert "cannot exceed 10000.00 GHS" in errors_on(changeset).amount
    end

    test "includes signature in dynamic QR" do
      %{terminal: terminal} = create_merchant_with_terminal()

      {:ok, qr_data} = QR.generate_dynamic_qr(terminal.terminal_id, %{
        amount: Decimal.new("75.50")
      })

      {:ok, parsed} = QR.parse_payload(qr_data.payload)
      assert parsed.signature != nil
      assert is_binary(parsed.signature)
    end
  end

  # ============================================================================
  # Payload Parsing Tests
  # ============================================================================

  describe "parse_payload/1" do
    test "parses static QR payload" do
      %{terminal: terminal, merchant: merchant} = create_merchant_with_terminal()
      {:ok, qr_data} = QR.generate_static_qr(terminal.terminal_id)

      assert {:ok, parsed} = QR.parse_payload(qr_data.payload)
      assert parsed.type == :static
      assert parsed.terminal_id == terminal.terminal_id
      assert parsed.merchant_code == merchant.merchant_code
    end

    test "parses dynamic QR payload" do
      %{terminal: terminal} = create_merchant_with_terminal()
      {:ok, qr_data} = QR.generate_dynamic_qr(terminal.terminal_id, %{
        amount: Decimal.new("99.99"),
        reference: "REF-123"
      })

      assert {:ok, parsed} = QR.parse_payload(qr_data.payload)
      assert parsed.type == :dynamic
      assert parsed.amount == Decimal.new("99.99")
      assert parsed.reference == "REF-123"
    end

    test "returns error for invalid payload format" do
      assert {:error, :invalid_payload} = QR.parse_payload("not-a-valid-qr")
    end

    test "returns error for corrupted payload" do
      assert {:error, :invalid_payload} = QR.parse_payload("SHIKA.v1.corrupted.data")
    end
  end

  # ============================================================================
  # Signature Verification Tests
  # ============================================================================

  describe "verify_signature/1" do
    test "verifies valid dynamic QR signature" do
      %{terminal: terminal} = create_merchant_with_terminal()
      {:ok, qr_data} = QR.generate_dynamic_qr(terminal.terminal_id, %{
        amount: Decimal.new("25.00")
      })

      {:ok, parsed} = QR.parse_payload(qr_data.payload)
      assert QR.verify_signature(parsed) == :ok
    end

    test "detects tampered amount" do
      %{terminal: terminal} = create_merchant_with_terminal()
      {:ok, qr_data} = QR.generate_dynamic_qr(terminal.terminal_id, %{
        amount: Decimal.new("25.00")
      })

      {:ok, parsed} = QR.parse_payload(qr_data.payload)
      # Simulate tampering
      tampered = Map.put(parsed, :amount, Decimal.new("2500.00"))

      assert {:error, :invalid_signature} = QR.verify_signature(tampered)
    end

    test "static QR does not require signature verification" do
      %{terminal: terminal} = create_merchant_with_terminal()
      {:ok, qr_data} = QR.generate_static_qr(terminal.terminal_id)

      {:ok, parsed} = QR.parse_payload(qr_data.payload)
      assert QR.verify_signature(parsed) == :ok
    end
  end

  # ============================================================================
  # QR Validation Tests
  # ============================================================================

  describe "validate_qr/1" do
    test "validates static QR for payment" do
      %{terminal: terminal, merchant: merchant} = create_merchant_with_terminal()
      {:ok, qr_data} = QR.generate_static_qr(terminal.terminal_id)

      assert {:ok, validation} = QR.validate_qr(qr_data.payload)
      assert validation.valid == true
      assert validation.terminal.id == terminal.id
      assert validation.merchant.id == merchant.id
    end

    test "validates dynamic QR for payment" do
      %{terminal: terminal} = create_merchant_with_terminal()
      {:ok, qr_data} = QR.generate_dynamic_qr(terminal.terminal_id, %{
        amount: Decimal.new("150.00"),
        reference: "INV-2024"
      })

      assert {:ok, validation} = QR.validate_qr(qr_data.payload)
      assert validation.valid == true
      assert validation.amount == Decimal.new("150.00")
      assert validation.reference == "INV-2024"
    end

    test "rejects expired dynamic QR" do
      %{terminal: terminal} = create_merchant_with_terminal()
      {:ok, qr_data} = QR.generate_dynamic_qr(terminal.terminal_id, %{
        amount: Decimal.new("50.00"),
        expires_in: 0  # Immediately expired
      })

      # Wait a moment to ensure expiration
      Process.sleep(10)

      assert {:error, :qr_expired} = QR.validate_qr(qr_data.payload)
    end

    test "rejects QR with invalid signature" do
      # Create a payload with bad signature
      # Format: SHIKA.v1.dynamic.<terminal_id>.<merchant_code>.<amount_pesewas>.<ref_encoded>.<expires_str>.<signature>
      # Amount is in pesewas (10000 = 100.00 GHS), ref is Base64 encoded, expires is future date
      bad_payload = "SHIKA.v1.dynamic.TRMFAKE123.MCH123.10000._empty_.2099-12-25T00:00:00Z.bad_sig"

      assert {:error, :invalid_signature} = QR.validate_qr(bad_payload)
    end

    test "rejects QR for suspended merchant" do
      %{terminal: terminal, merchant: merchant} = create_merchant_with_terminal()
      {:ok, qr_data} = QR.generate_static_qr(terminal.terminal_id)

      # Suspend merchant after QR generation
      {:ok, _} = Merchants.suspend_merchant(merchant, "Compliance issue")

      assert {:error, :merchant_suspended} = QR.validate_qr(qr_data.payload)
    end

    test "rejects QR for inactive terminal" do
      %{terminal: terminal} = create_merchant_with_terminal()
      {:ok, qr_data} = QR.generate_static_qr(terminal.terminal_id)

      # Deactivate terminal after QR generation
      {:ok, _} = Merchants.deactivate_terminal(terminal)

      assert {:error, :terminal_inactive} = QR.validate_qr(qr_data.payload)
    end
  end

  # ============================================================================
  # GHQR Format Tests (Ghana QR Standard Compatibility)
  # ============================================================================

  describe "GHQR format compatibility" do
    test "generates payload with GHQR-compatible structure" do
      %{terminal: terminal} = create_merchant_with_terminal()
      {:ok, qr_data} = QR.generate_static_qr(terminal.terminal_id)

      # GHQR uses EMVCo-based format
      assert String.starts_with?(qr_data.payload, "SHIKA.v1.")
    end

    test "includes currency code (GHS)" do
      %{terminal: terminal} = create_merchant_with_terminal()
      {:ok, qr_data} = QR.generate_dynamic_qr(terminal.terminal_id, %{
        amount: Decimal.new("100.00")
      })

      {:ok, parsed} = QR.parse_payload(qr_data.payload)
      assert parsed.currency == "GHS"
    end

    test "includes country code (GH)" do
      %{terminal: terminal} = create_merchant_with_terminal()
      {:ok, qr_data} = QR.generate_static_qr(terminal.terminal_id)

      {:ok, parsed} = QR.parse_payload(qr_data.payload)
      assert parsed.country_code == "GH"
    end
  end

  # ============================================================================
  # QR Code Image Generation Tests
  # ============================================================================

  describe "generate_qr_image/2" do
    test "generates PNG image from payload" do
      %{terminal: terminal} = create_merchant_with_terminal()
      {:ok, qr_data} = QR.generate_static_qr(terminal.terminal_id)

      assert {:ok, image_data} = QR.generate_qr_image(qr_data.payload)
      assert is_binary(image_data)
      # PNG magic bytes
      assert <<0x89, "PNG", _rest::binary>> = image_data
    end

    test "generates SVG image with format option" do
      %{terminal: terminal} = create_merchant_with_terminal()
      {:ok, qr_data} = QR.generate_static_qr(terminal.terminal_id)

      assert {:ok, svg_data} = QR.generate_qr_image(qr_data.payload, format: :svg)
      assert is_binary(svg_data)
      assert String.contains?(svg_data, "<svg")
    end

    test "respects size option" do
      %{terminal: terminal} = create_merchant_with_terminal()
      {:ok, qr_data} = QR.generate_static_qr(terminal.terminal_id)

      {:ok, small} = QR.generate_qr_image(qr_data.payload, size: 100)
      {:ok, large} = QR.generate_qr_image(qr_data.payload, size: 500)

      assert byte_size(large) > byte_size(small)
    end
  end

  # ============================================================================
  # Dynamic QR Expiration Tests
  # ============================================================================

  describe "dynamic QR expiration" do
    test "default expiration is 15 minutes" do
      %{terminal: terminal} = create_merchant_with_terminal()
      {:ok, qr_data} = QR.generate_dynamic_qr(terminal.terminal_id, %{
        amount: Decimal.new("50.00")
      })

      # Should expire in ~15 minutes
      diff = DateTime.diff(qr_data.expires_at, DateTime.utc_now(), :minute)
      assert diff >= 14 and diff <= 15
    end

    test "custom expiration time" do
      %{terminal: terminal} = create_merchant_with_terminal()
      {:ok, qr_data} = QR.generate_dynamic_qr(terminal.terminal_id, %{
        amount: Decimal.new("50.00"),
        expires_in: 30  # 30 minutes
      })

      diff = DateTime.diff(qr_data.expires_at, DateTime.utc_now(), :minute)
      assert diff >= 29 and diff <= 30
    end

    test "maximum expiration is 24 hours" do
      %{terminal: terminal} = create_merchant_with_terminal()
      {:ok, qr_data} = QR.generate_dynamic_qr(terminal.terminal_id, %{
        amount: Decimal.new("50.00"),
        expires_in: 2000  # Try to set > 24 hours
      })

      # Should be capped at 24 hours
      diff = DateTime.diff(qr_data.expires_at, DateTime.utc_now(), :minute)
      assert diff <= 24 * 60
    end
  end
end
