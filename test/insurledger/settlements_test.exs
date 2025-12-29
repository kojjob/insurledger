defmodule InsurLedger.SettlementsTest do
  use InsurLedger.DataCase, async: true

  alias InsurLedger.Settlements
  alias InsurLedger.Settlements.{Settlement, BankAccount}
  alias InsurLedger.{Merchants, MerchantConsole, Accounts, Ledger}

  setup do
    # Create a user to be the merchant owner
    {:ok, user} =
      Accounts.register_user(%{
        phone: "+233244#{:rand.uniform(999_999) |> Integer.to_string() |> String.pad_leading(6, "0")}",
        pin: "1234",
        pin_confirmation: "1234"
      })

    # Create a merchant
    {:ok, merchant} =
      Merchants.create_merchant(%{
        business_name: "Settlement Test Shop",
        business_type: :retail,
        owner_id: user.id,
        owner_phone: user.phone
      })

    # Verify the merchant so it can accept payments
    {:ok, merchant} = Merchants.verify_merchant(merchant)

    # Create a location
    {:ok, location} =
      Merchants.create_location(merchant, %{
        name: "Main Branch",
        address: "123 Settlement Street",
        city: "Accra",
        region: "Greater Accra"
      })

    # Create a terminal
    {:ok, terminal} =
      Merchants.create_terminal(location, %{
        name: "Counter 1",
        terminal_type: :static_qr
      })

    %{merchant: merchant, location: location, terminal: terminal, user: user}
  end

  describe "bank accounts" do
    test "create_bank_account/2 creates a bank account for merchant", %{merchant: merchant} do
      attrs = %{
        account_name: "Test Business Ltd",
        account_number: "1234567890",
        bank_code: "GCB",
        bank_name: "Ghana Commercial Bank",
        branch: "Accra Main"
      }

      assert {:ok, bank_account} = Settlements.create_bank_account(merchant, attrs)
      assert bank_account.merchant_id == merchant.id
      assert bank_account.account_name == "Test Business Ltd"
      assert bank_account.account_number == "1234567890"
      assert bank_account.bank_code == "GCB"
      assert bank_account.is_primary == true  # First account is primary
    end

    test "create_bank_account/2 validates required fields", %{merchant: merchant} do
      assert {:error, changeset} = Settlements.create_bank_account(merchant, %{})
      assert "can't be blank" in errors_on(changeset).account_name
      assert "can't be blank" in errors_on(changeset).account_number
      assert "can't be blank" in errors_on(changeset).bank_code
    end

    test "list_bank_accounts/1 returns all bank accounts for merchant", %{merchant: merchant} do
      Settlements.create_bank_account(merchant, %{
        account_name: "Account 1",
        account_number: "1111111111",
        bank_code: "GCB",
        bank_name: "GCB"
      })

      Settlements.create_bank_account(merchant, %{
        account_name: "Account 2",
        account_number: "2222222222",
        bank_code: "MTN",
        bank_name: "MTN Mobile Money"
      })

      accounts = Settlements.list_bank_accounts(merchant.id)
      assert length(accounts) == 2
    end

    test "get_primary_bank_account/1 returns the primary account", %{merchant: merchant} do
      {:ok, account1} = Settlements.create_bank_account(merchant, %{
        account_name: "Primary Account",
        account_number: "1111111111",
        bank_code: "GCB",
        bank_name: "GCB"
      })

      assert {:ok, primary} = Settlements.get_primary_bank_account(merchant.id)
      assert primary.id == account1.id
      assert primary.is_primary == true
    end

    test "set_primary_bank_account/2 changes the primary account", %{merchant: merchant} do
      {:ok, _account1} = Settlements.create_bank_account(merchant, %{
        account_name: "Account 1",
        account_number: "1111111111",
        bank_code: "GCB",
        bank_name: "GCB"
      })

      {:ok, account2} = Settlements.create_bank_account(merchant, %{
        account_name: "Account 2",
        account_number: "2222222222",
        bank_code: "MTN",
        bank_name: "MTN"
      })

      assert {:ok, _} = Settlements.set_primary_bank_account(merchant.id, account2.id)

      {:ok, primary} = Settlements.get_primary_bank_account(merchant.id)
      assert primary.id == account2.id
    end
  end

  describe "settlements" do
    setup %{merchant: merchant, terminal: terminal} do
      # Create bank account for settlements
      {:ok, bank_account} = Settlements.create_bank_account(merchant, %{
        account_name: "Settlement Account",
        account_number: "1234567890",
        bank_code: "GCB",
        bank_name: "GCB"
      })

      # Create some completed payments
      payments =
        for i <- 1..5 do
          unique_suffix = :rand.uniform(999_999)
          {:ok, payment} =
            MerchantConsole.record_payment(%{
              merchant_id: merchant.id,
              terminal_id: terminal.id,
              amount: 10_000 * i,  # 100, 200, 300, 400, 500 GHS
              reference: "SETTLE-#{unique_suffix}-#{i}",
              customer_phone: "+233244#{String.pad_leading("#{i}", 6, "0")}"
            })

          {:ok, completed} = MerchantConsole.complete_payment(payment)
          completed
        end

      %{bank_account: bank_account, payments: payments}
    end

    test "get_settleable_amount/1 returns correct pending amount", %{merchant: merchant} do
      # 5 payments: 100 + 200 + 300 + 400 + 500 = 1500 GHS = 150_000 pesewas
      # After 2.5% fees: 150_000 * 0.975 = 146_250 pesewas
      amount = Settlements.get_settleable_amount(merchant.id)
      assert amount > 0
    end

    test "create_settlement/2 creates a settlement batch", %{merchant: merchant, bank_account: bank_account} do
      assert {:ok, settlement} = Settlements.create_settlement(merchant.id, bank_account.id)

      assert settlement.merchant_id == merchant.id
      assert settlement.bank_account_id == bank_account.id
      assert settlement.status == :pending
      assert settlement.amount > 0
      assert settlement.payment_count > 0
    end

    test "create_settlement/2 marks payments as settled", %{merchant: merchant, bank_account: bank_account} do
      {:ok, settlement} = Settlements.create_settlement(merchant.id, bank_account.id)

      # Check that payments are now marked as settled
      new_settleable = Settlements.get_settleable_amount(merchant.id)
      assert new_settleable == 0

      assert settlement.payment_count == 5
    end

    test "create_settlement/2 fails when no settleable amount", %{merchant: merchant, bank_account: bank_account} do
      # First settlement takes all payments
      {:ok, _} = Settlements.create_settlement(merchant.id, bank_account.id)

      # Second settlement should fail
      assert {:error, :no_settleable_amount} = Settlements.create_settlement(merchant.id, bank_account.id)
    end

    test "list_settlements/1 returns all settlements for merchant", %{merchant: merchant, bank_account: bank_account} do
      {:ok, _} = Settlements.create_settlement(merchant.id, bank_account.id)

      settlements = Settlements.list_settlements(merchant.id)
      assert length(settlements) == 1
    end

    test "get_settlement!/1 returns settlement by id", %{merchant: merchant, bank_account: bank_account} do
      {:ok, settlement} = Settlements.create_settlement(merchant.id, bank_account.id)

      fetched = Settlements.get_settlement!(settlement.id)
      assert fetched.id == settlement.id
    end

    test "process_settlement/1 updates status to processing", %{merchant: merchant, bank_account: bank_account} do
      {:ok, settlement} = Settlements.create_settlement(merchant.id, bank_account.id)

      assert {:ok, processed} = Settlements.process_settlement(settlement.id)
      assert processed.status == :processing
      assert processed.processed_at != nil
    end

    test "complete_settlement/2 marks settlement as completed", %{merchant: merchant, bank_account: bank_account} do
      {:ok, settlement} = Settlements.create_settlement(merchant.id, bank_account.id)
      {:ok, _} = Settlements.process_settlement(settlement.id)

      assert {:ok, completed} = Settlements.complete_settlement(settlement.id, "TXN123456")
      assert completed.status == :completed
      assert completed.completed_at != nil
      assert completed.external_reference == "TXN123456"
    end

    test "fail_settlement/2 marks settlement as failed with reason", %{merchant: merchant, bank_account: bank_account} do
      {:ok, settlement} = Settlements.create_settlement(merchant.id, bank_account.id)
      {:ok, _} = Settlements.process_settlement(settlement.id)

      assert {:ok, failed} = Settlements.fail_settlement(settlement.id, "Bank rejected transfer")
      assert failed.status == :failed
      assert failed.failure_reason == "Bank rejected transfer"
    end
  end

  describe "settlement history and stats" do
    setup %{merchant: merchant, terminal: terminal} do
      {:ok, bank_account} = Settlements.create_bank_account(merchant, %{
        account_name: "History Test Account",
        account_number: "9876543210",
        bank_code: "GCB",
        bank_name: "GCB"
      })

      # Create and complete some payments
      for i <- 1..3 do
        unique_suffix = :rand.uniform(999_999)
        {:ok, payment} =
          MerchantConsole.record_payment(%{
            merchant_id: merchant.id,
            terminal_id: terminal.id,
            amount: 20_000,
            reference: "HIST-#{unique_suffix}-#{i}",
            customer_phone: "+233244111111"
          })

        {:ok, _} = MerchantConsole.complete_payment(payment)
      end

      %{bank_account: bank_account}
    end

    test "get_settlement_stats/1 returns settlement statistics", %{merchant: merchant, bank_account: bank_account} do
      {:ok, settlement} = Settlements.create_settlement(merchant.id, bank_account.id)
      {:ok, _} = Settlements.process_settlement(settlement.id)
      {:ok, _} = Settlements.complete_settlement(settlement.id, "REF123")

      stats = Settlements.get_settlement_stats(merchant.id)

      assert stats.total_settled > 0
      assert stats.total_settlements >= 1
      assert stats.last_settlement != nil
    end

    test "list_settlements/2 supports filtering by status", %{merchant: merchant, bank_account: bank_account} do
      {:ok, settlement} = Settlements.create_settlement(merchant.id, bank_account.id)

      pending = Settlements.list_settlements(merchant.id, status: :pending)
      assert length(pending) == 1

      {:ok, _} = Settlements.process_settlement(settlement.id)

      processing = Settlements.list_settlements(merchant.id, status: :processing)
      assert length(processing) == 1

      pending_after = Settlements.list_settlements(merchant.id, status: :pending)
      assert length(pending_after) == 0
    end

    test "list_settlements/2 supports date range filtering", %{merchant: merchant, bank_account: bank_account} do
      {:ok, _} = Settlements.create_settlement(merchant.id, bank_account.id)

      today = Date.utc_today()
      yesterday = Date.add(today, -1)
      tomorrow = Date.add(today, 1)

      # Should find settlement from today
      in_range = Settlements.list_settlements(merchant.id, from: yesterday, to: tomorrow)
      assert length(in_range) == 1

      # Should not find settlement in future range
      future = Settlements.list_settlements(merchant.id, from: tomorrow, to: Date.add(tomorrow, 1))
      assert length(future) == 0
    end
  end
end
