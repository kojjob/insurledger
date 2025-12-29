defmodule InsurLedger.LedgerTest do
  use InsurLedger.DataCase, async: false

  alias InsurLedger.Ledger
  alias InsurLedger.Ledger.Account

  describe "accounts" do
    test "create_account/1 creates a ledger account with valid attrs" do
      attrs = %{
        code: "WALLET:user_123",
        name: "User 123 Wallet",
        account_type: :liability,
        currency: "GHS"
      }

      assert {:ok, %Account{} = account} = Ledger.create_account(attrs)
      assert account.code == "WALLET:user_123"
      assert account.name == "User 123 Wallet"
      assert account.account_type == :liability
      assert account.currency == "GHS"
      assert account.balance == 0
      assert is_nil(account.locked_at)
    end

    test "create_account/1 enforces unique code" do
      attrs = %{code: "WALLET:unique_test", name: "Test", account_type: :liability}

      assert {:ok, _} = Ledger.create_account(attrs)
      assert {:error, changeset} = Ledger.create_account(attrs)
      assert "has already been taken" in errors_on(changeset).code
    end

    test "create_account/1 validates required fields" do
      assert {:error, changeset} = Ledger.create_account(%{})
      errors = errors_on(changeset)

      assert "can't be blank" in errors.code
      assert "can't be blank" in errors.name
      assert "can't be blank" in errors.account_type
    end

    test "get_account!/1 returns account by id" do
      {:ok, account} =
        Ledger.create_account(%{
          code: "TEST:get_by_id",
          name: "Test Account",
          account_type: :asset
        })

      fetched = Ledger.get_account!(account.id)
      assert fetched.id == account.id
    end

    test "get_account_by_code/1 returns account by code" do
      {:ok, account} =
        Ledger.create_account(%{
          code: "TEST:by_code",
          name: "Test Account",
          account_type: :asset
        })

      assert {:ok, fetched} = Ledger.get_account_by_code("TEST:by_code")
      assert fetched.id == account.id
    end

    test "get_account_by_code/1 returns error for missing account" do
      assert {:error, :not_found} = Ledger.get_account_by_code("NONEXISTENT")
    end

    test "lock_account/1 prevents further operations" do
      {:ok, account} =
        Ledger.create_account(%{
          code: "TEST:lockable",
          name: "Lockable Account",
          account_type: :liability
        })

      assert {:ok, locked} = Ledger.lock_account(account)
      assert not is_nil(locked.locked_at)
    end
  end

  describe "credit/4 and debit/4" do
    setup do
      {:ok, wallet} =
        Ledger.create_account(%{
          code: "WALLET:credit_test",
          name: "Test Wallet",
          account_type: :liability
        })

      {:ok, revenue} =
        Ledger.create_account(%{
          code: "REVENUE:fees",
          name: "Platform Fees",
          account_type: :revenue
        })

      %{wallet: wallet, revenue: revenue}
    end

    test "credit/4 increases account balance", %{wallet: wallet} do
      tx_id = Ecto.UUID.generate()

      assert {:ok, entry} = Ledger.credit(wallet, 10_000, tx_id, "Initial deposit")
      assert entry.amount == 10_000
      assert entry.balance_after == 10_000
      assert entry.transaction_id == tx_id
      assert entry.description == "Initial deposit"

      # Verify account balance updated
      updated = Ledger.get_account!(wallet.id)
      assert updated.balance == 10_000
    end

    test "debit/4 decreases account balance", %{wallet: wallet} do
      tx_id = Ecto.UUID.generate()

      # First credit to have balance
      {:ok, _} = Ledger.credit(wallet, 50_000, tx_id, "Deposit")

      # Now debit
      tx_id2 = Ecto.UUID.generate()
      assert {:ok, entry} = Ledger.debit(wallet, 20_000, tx_id2, "Withdrawal")
      assert entry.amount == -20_000
      assert entry.balance_after == 30_000

      updated = Ledger.get_account!(wallet.id)
      assert updated.balance == 30_000
    end

    test "debit/4 fails when insufficient balance", %{wallet: wallet} do
      tx_id = Ecto.UUID.generate()

      # Wallet has 0 balance
      assert {:error, :insufficient_balance} = Ledger.debit(wallet, 10_000, tx_id, "Overdraft")

      # Balance unchanged
      updated = Ledger.get_account!(wallet.id)
      assert updated.balance == 0
    end

    test "operations fail on locked accounts", %{wallet: wallet} do
      {:ok, locked} = Ledger.lock_account(wallet)
      tx_id = Ecto.UUID.generate()

      assert {:error, :account_locked} = Ledger.credit(locked, 10_000, tx_id, "Test")
      assert {:error, :account_locked} = Ledger.debit(locked, 10_000, tx_id, "Test")
    end
  end

  describe "transfer/5" do
    setup do
      {:ok, source} =
        Ledger.create_account(%{
          code: "WALLET:source",
          name: "Source Wallet",
          account_type: :liability
        })

      {:ok, dest} =
        Ledger.create_account(%{
          code: "WALLET:dest",
          name: "Destination Wallet",
          account_type: :liability
        })

      # Fund the source account
      tx_id = Ecto.UUID.generate()
      {:ok, _} = Ledger.credit(source, 100_000, tx_id, "Initial funding")

      %{source: Ledger.get_account!(source.id), dest: dest}
    end

    test "transfer/5 moves funds between accounts", %{source: source, dest: dest} do
      assert {:ok, {debit_entry, credit_entry}} =
               Ledger.transfer(source, dest, 25_000, "Payment for goods")

      # Verify entries are balanced
      assert debit_entry.amount == -25_000
      assert credit_entry.amount == 25_000
      assert debit_entry.transaction_id == credit_entry.transaction_id

      # Verify balances
      updated_source = Ledger.get_account!(source.id)
      updated_dest = Ledger.get_account!(dest.id)

      assert updated_source.balance == 75_000
      assert updated_dest.balance == 25_000
    end

    test "transfer/5 fails with insufficient balance", %{source: source, dest: dest} do
      assert {:error, :insufficient_balance} =
               Ledger.transfer(source, dest, 200_000, "Too much")

      # Balances unchanged
      assert Ledger.get_account!(source.id).balance == 100_000
      assert Ledger.get_account!(dest.id).balance == 0
    end

    test "transfer/5 fails with locked source account", %{source: source, dest: dest} do
      {:ok, locked_source} = Ledger.lock_account(source)

      assert {:error, :account_locked} =
               Ledger.transfer(locked_source, dest, 10_000, "Test")
    end

    test "transfer/5 fails with locked destination account", %{source: source, dest: dest} do
      {:ok, locked_dest} = Ledger.lock_account(dest)

      assert {:error, :account_locked} =
               Ledger.transfer(source, locked_dest, 10_000, "Test")
    end

    test "transfer/5 fails with zero amount", %{source: source, dest: dest} do
      assert {:error, :invalid_amount} = Ledger.transfer(source, dest, 0, "Zero")
    end

    test "transfer/5 fails with negative amount", %{source: source, dest: dest} do
      assert {:error, :invalid_amount} = Ledger.transfer(source, dest, -100, "Negative")
    end

    test "transfer/5 to same account fails", %{source: source} do
      assert {:error, :same_account} = Ledger.transfer(source, source, 1000, "Self")
    end
  end

  describe "concurrent transfers (row-level locking)" do
    setup do
      {:ok, account} =
        Ledger.create_account(%{
          code: "WALLET:concurrent",
          name: "Concurrent Test Wallet",
          account_type: :liability
        })

      {:ok, dest1} =
        Ledger.create_account(%{
          code: "WALLET:dest1",
          name: "Destination 1",
          account_type: :liability
        })

      {:ok, dest2} =
        Ledger.create_account(%{
          code: "WALLET:dest2",
          name: "Destination 2",
          account_type: :liability
        })

      # Fund with exactly 100 GHS (10000 pesewas)
      tx_id = Ecto.UUID.generate()
      {:ok, _} = Ledger.credit(account, 10_000, tx_id, "Funding")

      %{
        account: Ledger.get_account!(account.id),
        dest1: dest1,
        dest2: dest2
      }
    end

    test "concurrent transfers don't overdraft", %{account: account, dest1: dest1, dest2: dest2} do
      # Two concurrent transfers of 6000 pesewas each (total 12000)
      # Only one should succeed since balance is only 10000

      task1 =
        Task.async(fn ->
          Ledger.transfer(account, dest1, 6_000, "Transfer 1")
        end)

      task2 =
        Task.async(fn ->
          Ledger.transfer(account, dest2, 6_000, "Transfer 2")
        end)

      results = Task.await_many([task1, task2], :infinity)

      # Exactly one should succeed, one should fail
      successes = Enum.count(results, &match?({:ok, _}, &1))
      failures = Enum.count(results, &match?({:error, :insufficient_balance}, &1))

      assert successes == 1
      assert failures == 1

      # Verify final balances are consistent
      final_source = Ledger.get_account!(account.id)
      final_dest1 = Ledger.get_account!(dest1.id)
      final_dest2 = Ledger.get_account!(dest2.id)

      # Total should equal initial 10000
      total = final_source.balance + final_dest1.balance + final_dest2.balance
      assert total == 10_000

      # Source should have 4000 remaining
      assert final_source.balance == 4_000
    end
  end

  describe "entries" do
    test "list_entries/1 returns all entries for an account" do
      {:ok, account} =
        Ledger.create_account(%{
          code: "WALLET:entries_test",
          name: "Entries Test",
          account_type: :liability
        })

      tx1 = Ecto.UUID.generate()
      tx2 = Ecto.UUID.generate()

      {:ok, _} = Ledger.credit(account, 5_000, tx1, "First")
      {:ok, _} = Ledger.credit(account, 3_000, tx2, "Second")

      entries = Ledger.list_entries(account)

      assert length(entries) == 2
      assert Enum.all?(entries, &(&1.account_id == account.id))
    end

    test "get_entries_by_transaction/1 returns all entries for a transaction" do
      {:ok, source} =
        Ledger.create_account(%{
          code: "WALLET:tx_source",
          name: "TX Source",
          account_type: :liability
        })

      {:ok, dest} =
        Ledger.create_account(%{
          code: "WALLET:tx_dest",
          name: "TX Dest",
          account_type: :liability
        })

      # Fund and transfer
      fund_tx = Ecto.UUID.generate()
      {:ok, _} = Ledger.credit(source, 10_000, fund_tx, "Funding")

      {:ok, {debit, _credit}} = Ledger.transfer(source, dest, 5_000, "Transfer")
      transfer_tx = debit.transaction_id

      entries = Ledger.get_entries_by_transaction(transfer_tx)

      assert length(entries) == 2
      assert Enum.all?(entries, &(&1.transaction_id == transfer_tx))

      # Verify entries are balanced (sum to zero)
      sum = Enum.sum(Enum.map(entries, & &1.amount))
      assert sum == 0
    end
  end

  describe "balance verification" do
    test "account balance matches sum of entries" do
      {:ok, account} =
        Ledger.create_account(%{
          code: "WALLET:balance_verify",
          name: "Balance Verification",
          account_type: :liability
        })

      # Multiple operations
      {:ok, _} = Ledger.credit(account, 10_000, Ecto.UUID.generate(), "Credit 1")
      {:ok, _} = Ledger.credit(account, 5_000, Ecto.UUID.generate(), "Credit 2")
      {:ok, _} = Ledger.debit(account, 3_000, Ecto.UUID.generate(), "Debit 1")

      entries = Ledger.list_entries(account)
      calculated_balance = Enum.sum(Enum.map(entries, & &1.amount))

      account = Ledger.get_account!(account.id)
      assert account.balance == calculated_balance
      assert account.balance == 12_000
    end
  end
end
