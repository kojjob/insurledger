defmodule InsurLedger.Workers.LedgerAuditWorker do
  @moduledoc """
  Performs daily ledger balance verification and integrity checks.

  Runs daily at 2 AM via Oban cron to ensure the double-entry ledger
  maintains integrity. This is critical for financial compliance and
  early detection of bugs or data corruption.

  ## Audit Checks
  1. **Balance Verification**: Ensures sum of all entries = 0 (balanced books)
  2. **Account Balance Consistency**: Computed balance matches stored balance
  3. **Orphaned Entries**: Detects entries without valid accounts
  4. **Zero-Sum Verification**: Total of all entries should equal zero

  ## Alerts
  - Critical issues are logged at :error level
  - Summary metrics are logged at :info level
  - Discrepancies trigger alerts for manual review
  """
  use Oban.Worker,
    queue: :reconciliation,
    max_attempts: 1,
    priority: 3

  import Ecto.Query
  alias InsurLedger.Repo
  alias InsurLedger.Ledger.{Account, Entry}

  require Logger

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    Logger.info("[LedgerAuditWorker] Starting daily ledger audit")

    audit_start = System.monotonic_time(:millisecond)

    results = %{
      zero_sum_check: verify_zero_sum_balance(),
      transaction_balance_check: verify_transaction_balances(),
      account_consistency_check: verify_account_balances(),
      orphaned_entries_check: detect_orphaned_entries()
    }

    audit_duration = System.monotonic_time(:millisecond) - audit_start

    log_audit_summary(results, audit_duration)

    if all_checks_passed?(results) do
      Logger.info("[LedgerAuditWorker] All audit checks passed")
      :ok
    else
      Logger.error("[LedgerAuditWorker] Audit found issues - manual review required")
      # Still return :ok to prevent retry - issues need manual intervention
      :ok
    end
  end

  # Verifies the fundamental accounting equation: sum of all entries = 0.
  # In a properly maintained double-entry system with signed amounts,
  # debits (negative) should exactly offset credits (positive).
  defp verify_zero_sum_balance do
    result =
      Entry
      |> select([e], %{
        total_sum: coalesce(sum(e.amount), 0)
      })
      |> Repo.one()

    case result do
      %{total_sum: total} ->
        # Handle both Decimal and integer types
        is_zero = Decimal.equal?(Decimal.new(total), Decimal.new(0))

        if is_zero do
          Logger.debug("[LedgerAuditWorker] Zero-sum verified: entries balance to 0")
          {:ok, %{total_sum: 0}}
        else
          Logger.error(
            "[LedgerAuditWorker] CRITICAL: Zero-sum violation! " <>
              "Total sum of all entries: #{total} (should be 0)"
          )
          {:error, %{total_sum: total}}
        end

      nil ->
        Logger.debug("[LedgerAuditWorker] No ledger entries to verify")
        {:ok, %{total_sum: 0}}
    end
  end

  # Verifies each transaction has balanced entries (sum = 0 within transaction).
  defp verify_transaction_balances do
    # Find transactions where entries don't sum to zero
    unbalanced_query =
      Entry
      |> group_by([e], e.transaction_id)
      |> having([e], sum(e.amount) != 0)
      |> select([e], e.transaction_id)

    unbalanced_transactions = Repo.all(unbalanced_query)

    if Enum.empty?(unbalanced_transactions) do
      Logger.debug("[LedgerAuditWorker] All transactions are balanced")
      {:ok, %{unbalanced_count: 0}}
    else
      Logger.error(
        "[LedgerAuditWorker] CRITICAL: Found #{length(unbalanced_transactions)} unbalanced transactions: " <>
          "#{inspect(Enum.take(unbalanced_transactions, 5))}"
      )
      {:error, %{unbalanced_count: length(unbalanced_transactions), sample: Enum.take(unbalanced_transactions, 5)}}
    end
  end

  # Verifies stored account balances match computed balances from entries.
  defp verify_account_balances do
    # Get all accounts with their stored balances
    accounts = Repo.all(Account)

    mismatches =
      Enum.filter(accounts, fn account ->
        computed_balance = compute_account_balance(account.id)
        stored = Decimal.new(account.balance || 0)
        computed = Decimal.new(computed_balance)
        not Decimal.equal?(stored, computed)
      end)

    if Enum.empty?(mismatches) do
      Logger.debug("[LedgerAuditWorker] All #{length(accounts)} account balances are consistent")
      {:ok, %{checked: length(accounts), mismatches: 0}}
    else
      Logger.error(
        "[LedgerAuditWorker] CRITICAL: Found #{length(mismatches)} accounts with balance mismatches"
      )
      Enum.each(mismatches, fn account ->
        computed = compute_account_balance(account.id)
        Logger.error(
          "[LedgerAuditWorker] Account #{account.id}: stored=#{account.balance}, computed=#{computed}"
        )
      end)
      {:error, %{checked: length(accounts), mismatches: length(mismatches)}}
    end
  end

  # Computes account balance by summing all entry amounts.
  # Positive amounts are credits, negative are debits.
  defp compute_account_balance(account_id) do
    Entry
    |> where([e], e.account_id == ^account_id)
    |> select([e], coalesce(sum(e.amount), 0))
    |> Repo.one() || 0
  end

  # Detects ledger entries that reference non-existent accounts.
  defp detect_orphaned_entries do
    orphaned_query =
      Entry
      |> join(:left, [e], a in Account, on: e.account_id == a.id)
      |> where([e, a], is_nil(a.id))
      |> select([e], e.id)

    orphaned = Repo.all(orphaned_query)

    if Enum.empty?(orphaned) do
      Logger.debug("[LedgerAuditWorker] No orphaned entries detected")
      {:ok, %{orphaned_count: 0}}
    else
      Logger.error(
        "[LedgerAuditWorker] CRITICAL: Found #{length(orphaned)} orphaned entries: " <>
          "#{inspect(Enum.take(orphaned, 10))}"
      )
      {:error, %{orphaned_count: length(orphaned), sample: Enum.take(orphaned, 10)}}
    end
  end

  defp all_checks_passed?(results) do
    Enum.all?(results, fn {_check, result} ->
      match?({:ok, _}, result)
    end)
  end

  defp log_audit_summary(results, duration_ms) do
    passed = Enum.count(results, fn {_, r} -> match?({:ok, _}, r) end)
    failed = Enum.count(results, fn {_, r} -> match?({:error, _}, r) end)

    Logger.info(
      "[LedgerAuditWorker] Audit complete in #{duration_ms}ms: " <>
        "#{passed} checks passed, #{failed} checks failed"
    )
  end
end
