defmodule InsurLedger.ExportsTest do
  use InsurLedger.DataCase, async: true

  alias InsurLedger.Exports
  alias InsurLedger.{Merchants, MerchantConsole, Accounts, Settlements}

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
        business_name: "Export Test Shop",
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
        address: "123 Export Street",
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

  describe "export_transactions/2" do
    setup %{merchant: merchant, terminal: terminal} do
      # Create some completed payments
      payments =
        for i <- 1..3 do
          unique_suffix = :rand.uniform(999_999)
          {:ok, payment} =
            MerchantConsole.record_payment(%{
              merchant_id: merchant.id,
              terminal_id: terminal.id,
              amount: 10_000 * i,  # 100, 200, 300 GHS
              reference: "EXPORT-#{unique_suffix}-#{i}",
              customer_phone: "+233244#{String.pad_leading("#{i}", 6, "0")}"
            })

          {:ok, completed} = MerchantConsole.complete_payment(payment)
          completed
        end

      %{payments: payments}
    end

    test "returns CSV with headers when no transactions exist", %{merchant: _merchant} do
      # Use a non-existent merchant ID
      fake_merchant_id = Ecto.UUID.generate()

      assert {:ok, csv} = Exports.export_transactions(fake_merchant_id)

      # Should contain header row
      assert csv =~ "Reference"
      assert csv =~ "Customer Phone"
      assert csv =~ "Amount"
    end

    test "exports all transactions as CSV", %{merchant: merchant} do
      assert {:ok, csv} = Exports.export_transactions(merchant.id)

      # Check header
      assert csv =~ "Reference"
      assert csv =~ "Customer Phone"
      assert csv =~ "Amount"
      assert csv =~ "Status"

      # Check data rows exist
      lines = String.split(csv, "\n")
      assert length(lines) >= 4  # Header + 3 transactions
    end

    test "exports transactions with date filter", %{merchant: merchant} do
      today = Date.utc_today()
      yesterday = Date.add(today, -1)

      # Transactions from today
      assert {:ok, csv} = Exports.export_transactions(merchant.id, from: yesterday, to: today)
      lines = String.split(csv, "\n") |> Enum.reject(&(&1 == ""))
      assert length(lines) >= 4  # Header + 3 transactions

      # Transactions from future (should be empty)
      future = Date.add(today, 10)
      assert {:ok, future_csv} = Exports.export_transactions(merchant.id, from: future, to: Date.add(future, 1))
      future_lines = String.split(future_csv, "\n") |> Enum.reject(&(&1 == ""))
      assert length(future_lines) == 1  # Header only
    end

    test "exports transactions with status filter", %{merchant: merchant} do
      # Completed transactions
      assert {:ok, completed_csv} = Exports.export_transactions(merchant.id, status: :completed)
      completed_lines = String.split(completed_csv, "\n") |> Enum.reject(&(&1 == ""))
      assert length(completed_lines) >= 4  # Header + 3 completed

      # Pending transactions (none exist)
      assert {:ok, pending_csv} = Exports.export_transactions(merchant.id, status: :pending)
      pending_lines = String.split(pending_csv, "\n") |> Enum.reject(&(&1 == ""))
      assert length(pending_lines) == 1  # Header only
    end

    test "properly escapes CSV fields with special characters", %{merchant: merchant, terminal: terminal} do
      # Create a payment with special characters in reference
      unique_suffix = :rand.uniform(999_999)
      {:ok, payment} =
        MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          amount: 5000,
          reference: "REF,WITH,COMMAS-#{unique_suffix}",
          customer_phone: "+233244999999"
        })

      {:ok, _} = MerchantConsole.complete_payment(payment)

      assert {:ok, csv} = Exports.export_transactions(merchant.id)

      # Commas in data should be properly escaped with quotes
      assert csv =~ "\"REF,WITH,COMMAS"
    end
  end

  describe "count_exportable_transactions/2" do
    setup %{merchant: merchant, terminal: terminal} do
      for i <- 1..5 do
        unique_suffix = :rand.uniform(999_999)
        {:ok, payment} =
          MerchantConsole.record_payment(%{
            merchant_id: merchant.id,
            terminal_id: terminal.id,
            amount: 5000,
            reference: "COUNT-#{unique_suffix}-#{i}",
            customer_phone: "+233244111111"
          })

        {:ok, _} = MerchantConsole.complete_payment(payment)
      end

      :ok
    end

    test "returns correct count of transactions", %{merchant: merchant} do
      count = Exports.count_exportable_transactions(merchant.id)
      assert count == 5
    end

    test "returns count with date filter", %{merchant: merchant} do
      today = Date.utc_today()

      count = Exports.count_exportable_transactions(merchant.id, from: today, to: today)
      assert count == 5

      # Future date should have zero
      future = Date.add(today, 10)
      future_count = Exports.count_exportable_transactions(merchant.id, from: future, to: future)
      assert future_count == 0
    end

    test "returns count with status filter", %{merchant: merchant} do
      completed_count = Exports.count_exportable_transactions(merchant.id, status: :completed)
      assert completed_count == 5

      pending_count = Exports.count_exportable_transactions(merchant.id, status: :pending)
      assert pending_count == 0
    end
  end

  describe "export_settlements/2" do
    setup %{merchant: merchant, terminal: terminal} do
      # Create bank account
      {:ok, bank_account} = Settlements.create_bank_account(merchant, %{
        account_name: "Export Test Account",
        account_number: "1234567890",
        bank_code: "GCB",
        bank_name: "Ghana Commercial Bank"
      })

      # Create some payments and settlements
      for i <- 1..3 do
        unique_suffix = :rand.uniform(999_999)
        {:ok, payment} =
          MerchantConsole.record_payment(%{
            merchant_id: merchant.id,
            terminal_id: terminal.id,
            amount: 20_000,
            reference: "SETTLE-#{unique_suffix}-#{i}",
            customer_phone: "+233244222222"
          })

        {:ok, _} = MerchantConsole.complete_payment(payment)
      end

      # Create a settlement
      {:ok, settlement} = Settlements.create_settlement(merchant.id, bank_account.id)

      %{bank_account: bank_account, settlement: settlement}
    end

    test "returns CSV with headers when no settlements exist", %{merchant: _merchant} do
      fake_merchant_id = Ecto.UUID.generate()

      assert {:ok, csv} = Exports.export_settlements(fake_merchant_id)

      # Should contain header row
      assert csv =~ "Settlement ID"
      assert csv =~ "Gross Amount"
      assert csv =~ "Net Amount"
    end

    test "exports all settlements as CSV", %{merchant: merchant} do
      assert {:ok, csv} = Exports.export_settlements(merchant.id)

      # Check header
      assert csv =~ "Settlement ID"
      assert csv =~ "Gross Amount"
      assert csv =~ "Fees"
      assert csv =~ "Net Amount"
      assert csv =~ "Payment Count"
      assert csv =~ "Bank Account"

      # Check data rows exist
      lines = String.split(csv, "\n") |> Enum.reject(&(&1 == ""))
      assert length(lines) >= 2  # Header + at least 1 settlement
    end

    test "exports settlements with date filter", %{merchant: merchant} do
      today = Date.utc_today()
      yesterday = Date.add(today, -1)

      assert {:ok, csv} = Exports.export_settlements(merchant.id, from: yesterday, to: today)
      lines = String.split(csv, "\n") |> Enum.reject(&(&1 == ""))
      assert length(lines) >= 2  # Header + settlement
    end

    test "exports settlements with status filter", %{merchant: merchant} do
      # Pending settlements
      assert {:ok, pending_csv} = Exports.export_settlements(merchant.id, status: :pending)
      pending_lines = String.split(pending_csv, "\n") |> Enum.reject(&(&1 == ""))
      assert length(pending_lines) >= 2  # Header + pending settlement

      # Completed settlements (none exist)
      assert {:ok, completed_csv} = Exports.export_settlements(merchant.id, status: :completed)
      completed_lines = String.split(completed_csv, "\n") |> Enum.reject(&(&1 == ""))
      assert length(completed_lines) == 1  # Header only
    end

    test "masks bank account number in export", %{merchant: merchant, bank_account: bank_account} do
      assert {:ok, csv} = Exports.export_settlements(merchant.id)

      # Bank account should be masked
      refute csv =~ bank_account.account_number
      assert csv =~ "****"  # Masked portion should appear
    end
  end

  describe "count_exportable_settlements/2" do
    setup %{merchant: merchant, terminal: terminal} do
      {:ok, bank_account} = Settlements.create_bank_account(merchant, %{
        account_name: "Count Test Account",
        account_number: "0987654321",
        bank_code: "GCB",
        bank_name: "GCB"
      })

      # Create payments
      for i <- 1..2 do
        unique_suffix = :rand.uniform(999_999)
        {:ok, payment} =
          MerchantConsole.record_payment(%{
            merchant_id: merchant.id,
            terminal_id: terminal.id,
            amount: 15_000,
            reference: "SCOUNT-#{unique_suffix}-#{i}",
            customer_phone: "+233244333333"
          })

        {:ok, _} = MerchantConsole.complete_payment(payment)
      end

      # Create a settlement
      {:ok, _} = Settlements.create_settlement(merchant.id, bank_account.id)

      %{bank_account: bank_account}
    end

    test "returns correct count of settlements", %{merchant: merchant} do
      count = Exports.count_exportable_settlements(merchant.id)
      assert count == 1
    end

    test "returns count with status filter", %{merchant: merchant} do
      pending_count = Exports.count_exportable_settlements(merchant.id, status: :pending)
      assert pending_count == 1

      completed_count = Exports.count_exportable_settlements(merchant.id, status: :completed)
      assert completed_count == 0
    end
  end
end
