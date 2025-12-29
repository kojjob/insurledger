defmodule InsurLedger.MerchantConsoleTest do
  use InsurLedger.DataCase, async: true

  alias InsurLedger.MerchantConsole
  alias InsurLedger.{Merchants, Accounts, Ledger}

  describe "merchant payments" do
    setup do
      # Create a user to be the merchant owner
      {:ok, user} = Accounts.register_user(%{
        phone: "+233244#{:rand.uniform(999999) |> Integer.to_string() |> String.pad_leading(6, "0")}",
        pin: "1234",
        pin_confirmation: "1234"
      })

      # Create a merchant
      {:ok, merchant} = Merchants.create_merchant(%{
        business_name: "Test Shop",
        business_type: :retail,
        owner_id: user.id,
        owner_phone: user.phone
      })

      # Verify the merchant so it can accept payments
      {:ok, merchant} = Merchants.verify_merchant(merchant)

      # Create a location
      {:ok, location} = Merchants.create_location(merchant, %{
        name: "Main Branch",
        address: "123 Test Street",
        city: "Accra",
        region: "Greater Accra"
      })

      # Create a terminal
      {:ok, terminal} = Merchants.create_terminal(location, %{
        name: "Counter 1",
        terminal_type: :static_qr
      })

      # Create a customer user for payments
      {:ok, customer} = Accounts.register_user(%{
        phone: "+233201#{:rand.uniform(999999) |> Integer.to_string() |> String.pad_leading(6, "0")}",
        pin: "1234",
        pin_confirmation: "1234"
      })

      {:ok, %{
        merchant: merchant,
        location: location,
        terminal: terminal,
        customer: customer
      }}
    end

    test "record_payment/1 creates a merchant payment record", %{
      merchant: merchant,
      terminal: terminal,
      customer: customer
    } do
      attrs = %{
        merchant_id: merchant.id,
        terminal_id: terminal.id,
        customer_phone: customer.phone,
        amount: 100_00,
        currency: "GHS",
        reference: "PAY#{:crypto.strong_rand_bytes(8) |> Base.encode16()}",
        status: :completed
      }

      assert {:ok, payment} = MerchantConsole.record_payment(attrs)
      assert payment.amount == 100_00
      assert payment.status == :completed
      assert payment.merchant_id == merchant.id
      assert payment.terminal_id == terminal.id
    end

    test "record_payment/1 broadcasts to the merchant channel", %{
      merchant: merchant,
      terminal: terminal,
      customer: customer
    } do
      # Subscribe to the merchant's payment channel
      Phoenix.PubSub.subscribe(InsurLedger.PubSub, "merchant:#{merchant.id}:payments")

      attrs = %{
        merchant_id: merchant.id,
        terminal_id: terminal.id,
        customer_phone: customer.phone,
        amount: 50_00,
        currency: "GHS",
        reference: "PAY#{:crypto.strong_rand_bytes(8) |> Base.encode16()}",
        status: :completed
      }

      {:ok, payment} = MerchantConsole.record_payment(attrs)

      # Should receive the broadcast
      assert_receive {:new_payment, ^payment}
    end

    test "list_recent_payments/2 returns recent payments for a merchant", %{
      merchant: merchant,
      terminal: terminal,
      customer: customer
    } do
      # Create multiple payments
      for i <- 1..5 do
        {:ok, _} = MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          customer_phone: customer.phone,
          amount: i * 10_00,
          currency: "GHS",
          reference: "PAY#{i}#{:crypto.strong_rand_bytes(4) |> Base.encode16()}",
          status: :completed
        })
      end

      payments = MerchantConsole.list_recent_payments(merchant.id, limit: 3)
      assert length(payments) == 3
      # Should be ordered by most recent first
      assert hd(payments).amount == 50_00
    end

    test "get_merchant_stats/1 returns payment statistics", %{
      merchant: merchant,
      terminal: terminal,
      customer: customer
    } do
      # Create some payments
      for i <- 1..3 do
        {:ok, _} = MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          customer_phone: customer.phone,
          amount: 100_00,
          currency: "GHS",
          reference: "STAT#{i}#{:crypto.strong_rand_bytes(4) |> Base.encode16()}",
          status: :completed
        })
      end

      stats = MerchantConsole.get_merchant_stats(merchant.id)

      assert stats.total_today == 300_00
      assert stats.transaction_count_today == 3
    end

    test "get_merchant_balance/1 returns the settlement account balance", %{
      merchant: merchant
    } do
      # Get the settlement account and credit it
      merchant = Repo.preload(merchant, :settlement_account)
      tx_id = Ecto.UUID.generate()

      {:ok, _} = Ledger.credit(
        merchant.settlement_account,
        500_00,
        tx_id,
        "Test credit"
      )

      assert {:ok, 500_00} = MerchantConsole.get_merchant_balance(merchant.id)
    end

    test "get_payment/1 returns a specific payment", %{
      merchant: merchant,
      terminal: terminal,
      customer: customer
    } do
      {:ok, payment} = MerchantConsole.record_payment(%{
        merchant_id: merchant.id,
        terminal_id: terminal.id,
        customer_phone: customer.phone,
        amount: 75_00,
        currency: "GHS",
        reference: "GET#{:crypto.strong_rand_bytes(8) |> Base.encode16()}",
        status: :completed
      })

      assert {:ok, found} = MerchantConsole.get_payment(payment.id)
      assert found.id == payment.id
      assert found.amount == 75_00
    end

    test "get_payment/1 returns error for non-existent payment" do
      fake_id = Ecto.UUID.generate()
      assert {:error, :not_found} = MerchantConsole.get_payment(fake_id)
    end
  end

  describe "payment status" do
    setup do
      {:ok, user} = Accounts.register_user(%{
        phone: "+233244#{:rand.uniform(999999) |> Integer.to_string() |> String.pad_leading(6, "0")}",
        pin: "1234",
        pin_confirmation: "1234"
      })

      {:ok, merchant} = Merchants.create_merchant(%{
        business_name: "Status Test Shop",
        business_type: :services,
        owner_id: user.id,
        owner_phone: user.phone
      })

      {:ok, merchant} = Merchants.verify_merchant(merchant)

      {:ok, location} = Merchants.create_location(merchant, %{
        name: "Main",
        address: "456 Test Ave",
        city: "Kumasi",
        region: "Ashanti"
      })

      {:ok, terminal} = Merchants.create_terminal(location, %{
        name: "POS 1",
        terminal_type: :pos
      })

      {:ok, %{merchant: merchant, terminal: terminal}}
    end

    test "pending payments can be marked as completed", %{merchant: merchant, terminal: terminal} do
      {:ok, payment} = MerchantConsole.record_payment(%{
        merchant_id: merchant.id,
        terminal_id: terminal.id,
        customer_phone: "+233201234567",
        amount: 200_00,
        currency: "GHS",
        reference: "PEND#{:crypto.strong_rand_bytes(4) |> Base.encode16()}",
        status: :pending
      })

      assert payment.status == :pending

      {:ok, updated} = MerchantConsole.complete_payment(payment)
      assert updated.status == :completed
      assert updated.completed_at != nil
    end

    test "pending payments can be marked as failed", %{merchant: merchant, terminal: terminal} do
      {:ok, payment} = MerchantConsole.record_payment(%{
        merchant_id: merchant.id,
        terminal_id: terminal.id,
        customer_phone: "+233201234567",
        amount: 200_00,
        currency: "GHS",
        reference: "FAIL#{:crypto.strong_rand_bytes(4) |> Base.encode16()}",
        status: :pending
      })

      {:ok, updated} = MerchantConsole.fail_payment(payment, "Insufficient funds")
      assert updated.status == :failed
      assert updated.failed_at != nil
      assert updated.error_message == "Insufficient funds"
    end
  end
end
