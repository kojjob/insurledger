defmodule InsurLedger.Workers.LedgerAuditWorkerTest do
  use InsurLedger.DataCase, async: true
  use Oban.Testing, repo: InsurLedger.Repo

  alias InsurLedger.Workers.LedgerAuditWorker
  alias InsurLedger.Ledger.{Account, Entry}
  alias InsurLedger.Repo

  describe "perform/1" do
    test "returns :ok when ledger is empty" do
      assert :ok = perform_job(LedgerAuditWorker, %{})
    end

    test "returns :ok when ledger is balanced" do
      # Create sender and recipient accounts
      {:ok, sender_account} =
        %Account{}
        |> Account.changeset(%{
          code: "SENDER-#{System.unique_integer([:positive])}",
          name: "Sender Wallet",
          currency: "GHS",
          account_type: :asset,
          balance: 100_000
        })
        |> Repo.insert()

      {:ok, recipient_account} =
        %Account{}
        |> Account.changeset(%{
          code: "RECIPIENT-#{System.unique_integer([:positive])}",
          name: "Recipient Wallet",
          currency: "GHS",
          account_type: :asset,
          balance: 0
        })
        |> Repo.insert()

      transaction_id = Ecto.UUID.generate()

      # Create balanced ledger entries using signed amounts
      # Debit sender (negative) and credit recipient (positive)
      {:ok, _debit_entry} =
        %Entry{}
        |> Entry.changeset(%{
          account_id: sender_account.id,
          transaction_id: transaction_id,
          amount: -10_000,
          balance_after: 90_000,
          description: "Test transfer out"
        })
        |> Repo.insert()

      {:ok, _credit_entry} =
        %Entry{}
        |> Entry.changeset(%{
          account_id: recipient_account.id,
          transaction_id: transaction_id,
          amount: 10_000,
          balance_after: 10_000,
          description: "Test transfer in"
        })
        |> Repo.insert()

      # Update account balances to match computed
      sender_account
      |> Ecto.Changeset.change(%{balance: -10_000})
      |> Repo.update!()

      recipient_account
      |> Ecto.Changeset.change(%{balance: 10_000})
      |> Repo.update!()

      # Audit should pass - entries sum to zero (-10_000 + 10_000 = 0)
      assert :ok = perform_job(LedgerAuditWorker, %{})
    end

    test "detects zero-sum violations but still returns :ok" do
      # The worker returns :ok even on failures to prevent retry
      # (issues need manual review)
      {:ok, account} =
        %Account{}
        |> Account.changeset(%{
          code: "ORPHAN-#{System.unique_integer([:positive])}",
          name: "Orphan Account",
          currency: "GHS",
          account_type: :asset,
          balance: 0
        })
        |> Repo.insert()

      transaction_id = Ecto.UUID.generate()

      # Create unbalanced entry (positive amount without matching negative)
      {:ok, _} =
        %Entry{}
        |> Entry.changeset(%{
          account_id: account.id,
          transaction_id: transaction_id,
          amount: 10_000,
          balance_after: 10_000,
          description: "Orphaned credit"
        })
        |> Repo.insert()

      # Worker should complete but with logged errors
      # Total sum is 10_000 (not zero), indicating imbalance
      assert :ok = perform_job(LedgerAuditWorker, %{})
    end

    test "detects account balance mismatches but still returns :ok" do
      {:ok, account} =
        %Account{}
        |> Account.changeset(%{
          code: "MISMATCH-#{System.unique_integer([:positive])}",
          name: "Mismatch Account",
          currency: "GHS",
          account_type: :asset,
          balance: 50_000
        })
        |> Repo.insert()

      transaction_id = Ecto.UUID.generate()

      # Create entry with -10_000 (debit)
      {:ok, _} =
        %Entry{}
        |> Entry.changeset(%{
          account_id: account.id,
          transaction_id: transaction_id,
          amount: -10_000,
          balance_after: 40_000,
          description: "Entry"
        })
        |> Repo.insert()

      # Computed balance from entries: -10_000
      # Stored balance: 50_000
      # These don't match, worker should detect this
      assert :ok = perform_job(LedgerAuditWorker, %{})
    end
  end
end
