defmodule InsurLedger.PaymentOrchestratorTest do
  use InsurLedger.DataCase, async: false

  alias InsurLedger.PaymentOrchestrator
  alias InsurLedger.Ledger

  @moduledoc """
  Tests for the PaymentOrchestrator module.

  The PaymentOrchestrator is the smart routing layer that:
  - Routes domestic payments through GhIPSS MMI
  - Routes cross-border payments through PAPSS
  - Records shadow ledger entries for analytics
  """

  describe "execute_payment/1 for domestic payments" do
    setup do
      # Create shadow ledger accounts for tracking
      {:ok, user_shadow} =
        Ledger.create_account(%{
          code: "SHADOW:user_domestic_test",
          name: "User Shadow Account",
          account_type: :asset,
          currency: "GHS"
        })

      {:ok, merchant_shadow} =
        Ledger.create_account(%{
          code: "SHADOW:merchant_domestic_test",
          name: "Merchant Shadow Account",
          account_type: :liability,
          currency: "GHS"
        })

      payment_intent = %{
        type: :domestic,
        amount: 50_00,  # 50 GHS in pesewas
        currency: "GHS",
        source_phone: "+233241234567",
        destination_phone: "+233209876543",
        source_shadow_account_id: user_shadow.id,
        destination_shadow_account_id: merchant_shadow.id,
        description: "Payment for goods",
        idempotency_key: Ecto.UUID.generate()
      }

      %{
        intent: payment_intent,
        user_shadow: user_shadow,
        merchant_shadow: merchant_shadow
      }
    end

    test "successfully executes a domestic payment via GhIPSS", %{intent: intent} do
      assert {:ok, result} = PaymentOrchestrator.execute_payment(intent)

      # Should return a reference from GhIPSS
      assert result.reference != nil
      assert String.starts_with?(result.reference, "GH")

      # Should record shadow ledger entry
      assert result.ledger_entry != nil
      assert result.ledger_entry.amount == intent.amount
    end

    test "records shadow entries for domestic payment", %{
      intent: intent,
      user_shadow: user_shadow,
      merchant_shadow: merchant_shadow
    } do
      {:ok, _result} = PaymentOrchestrator.execute_payment(intent)

      # Verify shadow ledger entries were created
      user_entries = Ledger.list_entries(user_shadow)
      merchant_entries = Ledger.list_entries(merchant_shadow)

      assert length(user_entries) == 1
      assert length(merchant_entries) == 1

      # Debit from user shadow
      [user_entry] = user_entries
      assert user_entry.amount == -intent.amount

      # Credit to merchant shadow
      [merchant_entry] = merchant_entries
      assert merchant_entry.amount == intent.amount
    end

    test "returns error when GhIPSS is unavailable", %{intent: intent} do
      # Simulate GhIPSS being down
      intent = Map.put(intent, :_simulate_ghipss_error, :unavailable)

      assert {:error, :payment_rail_unavailable} =
               PaymentOrchestrator.execute_payment(intent)
    end

    test "returns error for invalid phone number format", %{intent: intent} do
      invalid_intent = Map.put(intent, :source_phone, "invalid")

      assert {:error, :invalid_phone_format} =
               PaymentOrchestrator.execute_payment(invalid_intent)
    end

    test "respects idempotency for duplicate requests", %{intent: intent} do
      {:ok, first_result} = PaymentOrchestrator.execute_payment(intent)

      # Same idempotency key should return same result
      {:ok, second_result} = PaymentOrchestrator.execute_payment(intent)

      assert first_result.reference == second_result.reference
    end

    test "returns error for zero amount", %{intent: intent} do
      zero_intent = Map.put(intent, :amount, 0)

      assert {:error, :invalid_amount} = PaymentOrchestrator.execute_payment(zero_intent)
    end

    test "returns error for negative amount", %{intent: intent} do
      negative_intent = Map.put(intent, :amount, -100)

      assert {:error, :invalid_amount} = PaymentOrchestrator.execute_payment(negative_intent)
    end
  end

  describe "execute_payment/1 for cross-border payments" do
    setup do
      {:ok, user_shadow} =
        Ledger.create_account(%{
          code: "SHADOW:user_crossborder_test",
          name: "User Shadow Account",
          account_type: :asset,
          currency: "GHS"
        })

      {:ok, recipient_shadow} =
        Ledger.create_account(%{
          code: "SHADOW:recipient_crossborder_test",
          name: "Recipient Shadow Account",
          account_type: :liability,
          currency: "XOF"
        })

      payment_intent = %{
        type: :cross_border,
        amount: 100_00,  # 100 GHS in pesewas
        source_currency: "GHS",
        destination_currency: "XOF",
        destination_country: "CI",  # Côte d'Ivoire
        source_phone: "+233241234567",
        destination_phone: "+2250701234567",
        source_shadow_account_id: user_shadow.id,
        destination_shadow_account_id: recipient_shadow.id,
        description: "Cross-border remittance",
        idempotency_key: Ecto.UUID.generate()
      }

      %{
        intent: payment_intent,
        user_shadow: user_shadow,
        recipient_shadow: recipient_shadow
      }
    end

    test "successfully executes a cross-border payment via PAPSS", %{intent: intent} do
      assert {:ok, result} = PaymentOrchestrator.execute_payment(intent)

      # Should return a reference from PAPSS
      assert result.reference != nil
      assert String.starts_with?(result.reference, "PAPSS")

      # Should record shadow ledger entry
      assert result.ledger_entry != nil
    end

    test "records shadow entries with FX conversion", %{
      intent: intent,
      user_shadow: user_shadow,
      recipient_shadow: recipient_shadow
    } do
      {:ok, result} = PaymentOrchestrator.execute_payment(intent)

      # Verify shadow entries
      user_entries = Ledger.list_entries(user_shadow)
      recipient_entries = Ledger.list_entries(recipient_shadow)

      assert length(user_entries) == 1
      assert length(recipient_entries) == 1

      # User debited in source currency
      [user_entry] = user_entries
      assert user_entry.amount == -intent.amount

      # Result should include FX information
      assert result.fx_rate != nil
      assert result.destination_amount != nil
    end

    test "returns error for unsupported destination country", %{intent: intent} do
      unsupported_intent = Map.put(intent, :destination_country, "XX")

      assert {:error, :unsupported_country} =
               PaymentOrchestrator.execute_payment(unsupported_intent)
    end

    test "returns error when PAPSS is unavailable", %{intent: intent} do
      intent = Map.put(intent, :_simulate_papss_error, :unavailable)

      assert {:error, :payment_rail_unavailable} =
               PaymentOrchestrator.execute_payment(intent)
    end

    test "validates destination currency matches country", %{intent: intent} do
      # Côte d'Ivoire uses XOF, not NGN
      invalid_intent = Map.put(intent, :destination_currency, "NGN")

      assert {:error, :currency_country_mismatch} =
               PaymentOrchestrator.execute_payment(invalid_intent)
    end
  end

  describe "get_payment_status/1" do
    setup do
      # Create shadow accounts for the ledger
      {:ok, source_account} = Ledger.create_account(%{
        code: "SHADOW:status_test_source_#{System.unique_integer([:positive])}",
        name: "Status Test Source",
        account_type: :asset,
        currency: "GHS"
      })

      {:ok, dest_account} = Ledger.create_account(%{
        code: "SHADOW:status_test_dest_#{System.unique_integer([:positive])}",
        name: "Status Test Dest",
        account_type: :liability,
        currency: "GHS"
      })

      intent = %{
        type: :domestic,
        amount: 50_00,
        source_phone: "+233241234567",
        destination_phone: "+233209876543",
        description: "Status test transfer",
        idempotency_key: "idem-status-test-#{System.unique_integer([:positive])}",
        source_shadow_account_id: source_account.id,
        destination_shadow_account_id: dest_account.id
      }

      {:ok, intent: intent}
    end

    test "returns status for domestic payment reference", %{intent: intent} do
      # First create a payment
      {:ok, result} = PaymentOrchestrator.execute_payment(intent)
      reference = result.reference

      # Now query its status
      assert {:ok, status} = PaymentOrchestrator.get_payment_status(reference)

      assert status.reference == reference
      assert status.status in [:pending, :completed, :failed]
    end

    test "returns error for unknown reference" do
      assert {:error, :not_found} =
               PaymentOrchestrator.get_payment_status("UNKNOWN123")
    end
  end

  describe "supported_countries/0" do
    test "returns list of PAPSS-supported countries" do
      countries = PaymentOrchestrator.supported_countries()

      assert is_list(countries)
      # Ghana should be the home country
      assert Enum.find(countries, &(&1.code == "GH"))
      # PAPSS covers West Africa
      assert Enum.any?(countries, &(&1.code == "CI"))  # Côte d'Ivoire
      assert Enum.any?(countries, &(&1.code == "NG"))  # Nigeria
    end
  end

  describe "get_fx_quote/2" do
    test "returns exchange rate for GHS to XOF" do
      assert {:ok, quote} =
               PaymentOrchestrator.get_fx_quote("GHS", "XOF", 100_00)

      assert quote.source_currency == "GHS"
      assert quote.destination_currency == "XOF"
      assert quote.rate > 0
      assert quote.destination_amount > 0
      assert quote.expires_at != nil
    end

    test "returns error for unsupported currency pair" do
      assert {:error, :unsupported_currency_pair} =
               PaymentOrchestrator.get_fx_quote("GHS", "USD", 100_00)
    end
  end

  describe "validate_recipient/2" do
    test "validates domestic recipient phone number" do
      assert {:ok, recipient} =
               PaymentOrchestrator.validate_recipient(:domestic, "+233241234567")

      assert recipient.phone == "+233241234567"
      assert is_binary(recipient.network)  # MTN, Vodafone, etc.
      assert is_binary(recipient.name)     # Name from mobile money
    end

    test "validates cross-border recipient" do
      assert {:ok, recipient} =
               PaymentOrchestrator.validate_recipient(:cross_border, %{
                 phone: "+2250701234567",
                 country: "CI"
               })

      assert recipient.phone == "+2250701234567"
      assert recipient.country == "CI"
    end

    test "returns error for invalid domestic phone" do
      assert {:error, :invalid_recipient} =
               PaymentOrchestrator.validate_recipient(:domestic, "invalid")
    end
  end

  describe "calculate_fees/1" do
    test "calculates fees for domestic payment" do
      intent = %{
        type: :domestic,
        amount: 100_00  # 100 GHS
      }

      assert {:ok, fees} = PaymentOrchestrator.calculate_fees(intent)

      assert fees.platform_fee >= 0
      assert fees.network_fee >= 0
      assert fees.total_fee >= 0
      assert fees.total_amount == intent.amount + fees.total_fee
    end

    test "calculates fees for cross-border payment" do
      intent = %{
        type: :cross_border,
        amount: 100_00,  # 100 GHS
        destination_country: "CI"
      }

      assert {:ok, fees} = PaymentOrchestrator.calculate_fees(intent)

      # Cross-border should include FX margin
      assert fees.platform_fee >= 0
      assert fees.fx_margin >= 0
      assert fees.papss_fee >= 0
      assert fees.total_fee >= 0
    end

    test "applies correct tier pricing for large amounts" do
      small_intent = %{type: :domestic, amount: 50_00}
      large_intent = %{type: :domestic, amount: 5000_00}

      {:ok, small_fees} = PaymentOrchestrator.calculate_fees(small_intent)
      {:ok, large_fees} = PaymentOrchestrator.calculate_fees(large_intent)

      # Fee percentage should be lower for larger amounts
      small_rate = small_fees.total_fee / small_intent.amount
      large_rate = large_fees.total_fee / large_intent.amount

      assert large_rate <= small_rate
    end
  end

  describe "transaction limits" do
    setup do
      {:ok, user_shadow} =
        Ledger.create_account(%{
          code: "SHADOW:limits_test",
          name: "Limits Test Account",
          account_type: :asset,
          currency: "GHS"
        })

      {:ok, merchant_shadow} =
        Ledger.create_account(%{
          code: "SHADOW:limits_merchant_test",
          name: "Limits Merchant Account",
          account_type: :liability,
          currency: "GHS"
        })

      %{user_shadow: user_shadow, merchant_shadow: merchant_shadow}
    end

    test "enforces single transaction limit", %{
      user_shadow: user_shadow,
      merchant_shadow: merchant_shadow
    } do
      # Assuming 10,000 GHS limit (1,000,000 pesewas)
      over_limit_intent = %{
        type: :domestic,
        amount: 2_000_000_00,  # 2,000,000 GHS - way over limit
        currency: "GHS",
        source_phone: "+233241234567",
        destination_phone: "+233209876543",
        source_shadow_account_id: user_shadow.id,
        destination_shadow_account_id: merchant_shadow.id,
        description: "Over limit payment",
        idempotency_key: Ecto.UUID.generate()
      }

      assert {:error, :exceeds_transaction_limit} =
               PaymentOrchestrator.execute_payment(over_limit_intent)
    end
  end

  describe "webhook callbacks" do
    setup do
      # Create shadow accounts for the ledger
      {:ok, source_account} = Ledger.create_account(%{
        code: "SHADOW:callback_source_#{System.unique_integer([:positive])}",
        name: "Callback Test Source",
        account_type: :asset,
        currency: "GHS"
      })

      {:ok, dest_account} = Ledger.create_account(%{
        code: "SHADOW:callback_dest_#{System.unique_integer([:positive])}",
        name: "Callback Test Dest",
        account_type: :liability,
        currency: "GHS"
      })

      domestic_intent = %{
        type: :domestic,
        amount: 50_00,
        source_phone: "+233241234567",
        destination_phone: "+233209876543",
        description: "Callback test transfer",
        idempotency_key: "idem-callback-#{System.unique_integer([:positive])}",
        source_shadow_account_id: source_account.id,
        destination_shadow_account_id: dest_account.id
      }

      crossborder_intent = %{
        type: :cross_border,
        amount: 100_00,
        source_phone: "+233241234567",
        destination_phone: "+2250701234567",
        destination_country: "CI",
        source_currency: "GHS",
        destination_currency: "XOF",
        description: "Cross-border callback test",
        idempotency_key: "idem-cb-crossborder-#{System.unique_integer([:positive])}",
        source_shadow_account_id: source_account.id,
        destination_shadow_account_id: dest_account.id
      }

      {:ok, domestic_intent: domestic_intent, crossborder_intent: crossborder_intent}
    end

    test "handles successful GhIPSS callback", %{domestic_intent: intent} do
      # First create a payment
      {:ok, result} = PaymentOrchestrator.execute_payment(intent)

      callback_data = %{
        reference: result.reference,
        status: "SUCCESS",
        external_reference: "MOMO_REF_123",
        completed_at: DateTime.utc_now()
      }

      assert {:ok, updated} =
               PaymentOrchestrator.handle_callback(:ghipss, callback_data)

      assert updated.status == :completed
    end

    test "handles failed GhIPSS callback", %{domestic_intent: intent} do
      # First create a payment with a new idempotency key
      intent = Map.put(intent, :idempotency_key, "idem-failed-#{System.unique_integer([:positive])}")
      {:ok, result} = PaymentOrchestrator.execute_payment(intent)

      callback_data = %{
        reference: result.reference,
        status: "FAILED",
        error_code: "INSUFFICIENT_FUNDS",
        failed_at: DateTime.utc_now()
      }

      assert {:ok, updated} =
               PaymentOrchestrator.handle_callback(:ghipss, callback_data)

      assert updated.status == :failed
      assert updated.error_code == "INSUFFICIENT_FUNDS"
    end

    test "handles PAPSS callback for cross-border payment", %{crossborder_intent: intent} do
      # First create a cross-border payment
      {:ok, result} = PaymentOrchestrator.execute_payment(intent)

      callback_data = %{
        reference: result.reference,
        status: "SETTLED",
        destination_amount: 50_000,
        destination_currency: "XOF",
        settlement_time: DateTime.utc_now()
      }

      assert {:ok, updated} =
               PaymentOrchestrator.handle_callback(:papss, callback_data)

      assert updated.status == :completed
    end
  end
end
