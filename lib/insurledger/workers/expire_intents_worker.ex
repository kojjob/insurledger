defmodule InsurLedger.Workers.ExpireIntentsWorker do
  @moduledoc """
  Expires stale P2P transfer intents.

  Runs every 5 minutes via Oban cron to find and expire intents that have been
  in "initiated" or "authorized" status for too long without being completed.

  This prevents zombie transactions from cluttering the system and ensures
  users aren't stuck with pending transfers indefinitely.

  ## Expiration Rules
  - "initiated" intents: Expire after 5 minutes (default QR expiry)
  - "authorized" intents: Expire after 30 minutes (payment processing window)
  """
  use Oban.Worker,
    queue: :reconciliation,
    max_attempts: 3,
    priority: 1

  import Ecto.Query
  alias InsurLedger.Repo
  alias InsurLedger.P2P.P2PTransferIntent

  require Logger

  # 5 minutes for initiated intents (matches QR expiry)
  @initiated_expiry_minutes 5
  # 30 minutes for authorized intents (payment processing window)
  @authorized_expiry_minutes 30

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    Logger.info("[ExpireIntentsWorker] Starting intent expiration check")

    initiated_count = expire_initiated_intents()
    authorized_count = expire_authorized_intents()

    total = initiated_count + authorized_count

    if total > 0 do
      Logger.info("[ExpireIntentsWorker] Expired #{total} intents (#{initiated_count} initiated, #{authorized_count} authorized)")
    else
      Logger.debug("[ExpireIntentsWorker] No intents to expire")
    end

    :ok
  end

  defp expire_initiated_intents do
    cutoff = DateTime.add(DateTime.utc_now(), -@initiated_expiry_minutes, :minute)

    {count, _} =
      P2PTransferIntent
      |> where([i], i.status == "initiated")
      |> where([i], i.inserted_at < ^cutoff)
      |> Repo.update_all(set: [
        status: "expired",
        failure_reason: "Intent expired - not confirmed within #{@initiated_expiry_minutes} minutes",
        updated_at: DateTime.utc_now()
      ])

    count
  end

  defp expire_authorized_intents do
    cutoff = DateTime.add(DateTime.utc_now(), -@authorized_expiry_minutes, :minute)

    {count, _} =
      P2PTransferIntent
      |> where([i], i.status == "authorized")
      |> where([i], i.updated_at < ^cutoff)
      |> Repo.update_all(set: [
        status: "expired",
        failure_reason: "Intent expired - payment not processed within #{@authorized_expiry_minutes} minutes",
        updated_at: DateTime.utc_now()
      ])

    count
  end
end
