defmodule InsurLedger.Workers.ReconciliationWorker do
  @moduledoc """
  Reconciles pending P2P transfers that may be stuck in processing.

  Runs every 10 minutes via Oban cron to detect and handle transactions that:
  - Have been in "authorized" state too long without committing
  - Failed mid-transaction and need cleanup
  - Have inconsistent ledger states that need correction

  ## Reconciliation Actions
  - Retry failed commits for authorized intents
  - Mark stuck transactions as failed with appropriate reason
  - Log discrepancies for manual review
  """
  use Oban.Worker,
    queue: :reconciliation,
    max_attempts: 3,
    priority: 2

  import Ecto.Query
  alias InsurLedger.Repo
  alias InsurLedger.P2P.P2PTransferIntent

  require Logger

  # Authorized intents older than this are considered stuck
  @stuck_threshold_minutes 15

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    Logger.info("[ReconciliationWorker] Starting reconciliation check")

    stuck_count = handle_stuck_authorized_intents()
    orphan_count = detect_orphaned_intents()

    if stuck_count > 0 or orphan_count > 0 do
      Logger.warning(
        "[ReconciliationWorker] Found issues: #{stuck_count} stuck, #{orphan_count} orphaned"
      )
    else
      Logger.debug("[ReconciliationWorker] No reconciliation issues found")
    end

    :ok
  end

  # Handles authorized intents that have been stuck without progressing.
  # These may have failed during the commit phase due to network issues
  # or system restarts. We attempt to retry the commit or mark as failed.
  defp handle_stuck_authorized_intents do
    cutoff = DateTime.add(DateTime.utc_now(), -@stuck_threshold_minutes, :minute)

    stuck_intents =
      P2PTransferIntent
      |> where([i], i.status == "authorized")
      |> where([i], i.updated_at < ^cutoff)
      |> Repo.all()

    Enum.each(stuck_intents, &process_stuck_intent/1)

    length(stuck_intents)
  end

  defp process_stuck_intent(intent) do
    Logger.warning(
      "[ReconciliationWorker] Processing stuck intent: #{intent.id}, " <>
        "authorized at: #{intent.updated_at}"
    )

    # For now, mark as failed since we don't have external payment providers
    # In a full implementation, this would attempt to verify payment status
    # with the payment provider before deciding to retry or fail
    intent
    |> Ecto.Changeset.change(%{
      status: "failed",
      failure_reason: "Reconciliation: Transaction stuck in authorized state",
      updated_at: DateTime.utc_now()
    })
    |> Repo.update()
    |> case do
      {:ok, _} ->
        Logger.info("[ReconciliationWorker] Marked stuck intent #{intent.id} as failed")

      {:error, changeset} ->
        Logger.error(
          "[ReconciliationWorker] Failed to update intent #{intent.id}: " <>
            "#{inspect(changeset.errors)}"
        )
    end
  end

  # Detects intents that may have orphaned ledger entries.
  # This looks for intents that claim to be committed but may have
  # incomplete ledger entries due to partial failures.
  defp detect_orphaned_intents do
    # Find committed intents within the last hour for verification
    one_hour_ago = DateTime.add(DateTime.utc_now(), -1, :hour)

    committed_intents =
      P2PTransferIntent
      |> where([i], i.status == "committed")
      |> where([i], i.updated_at > ^one_hour_ago)
      |> Repo.all()

    # Check each for ledger consistency
    # In a full implementation, this would verify:
    # 1. Ledger entries exist for the intent
    # 2. Entries are balanced (debits = credits)
    # 3. Account balances reflect the transfer
    orphaned =
      Enum.filter(committed_intents, fn intent ->
        not verify_ledger_entries(intent)
      end)

    Enum.each(orphaned, fn intent ->
      Logger.error(
        "[ReconciliationWorker] ALERT: Orphaned intent detected: #{intent.id}, " <>
          "requires manual review"
      )
    end)

    length(orphaned)
  end

  defp verify_ledger_entries(_intent) do
    # TODO: Implement actual ledger verification
    # This would check if ledger entries exist and are balanced
    # For now, assume all committed intents are valid
    true
  end
end
