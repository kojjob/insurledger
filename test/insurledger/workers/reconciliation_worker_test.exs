defmodule InsurLedger.Workers.ReconciliationWorkerTest do
  use InsurLedger.DataCase, async: true
  use Oban.Testing, repo: InsurLedger.Repo

  alias InsurLedger.Workers.ReconciliationWorker
  alias InsurLedger.P2P.P2PTransferIntent
  alias InsurLedger.Repo

  import InsurLedger.AccountsFixtures
  import Ecto.Query

  describe "perform/1" do
    setup do
      sender = user_fixture()
      recipient = user_fixture()
      {:ok, sender: sender, recipient: recipient}
    end

    test "marks stuck authorized intents as failed", %{sender: sender, recipient: recipient} do
      # Create an authorized intent that's been stuck for 20 minutes
      stuck_time = DateTime.add(DateTime.utc_now(), -20, :minute)

      {:ok, stuck_intent} =
        %P2PTransferIntent{}
        |> P2PTransferIntent.changeset(%{
          from_user_id: sender.id,
          to_user_id: recipient.id,
          amount_cents: 10_000,
          reference: "TEST-STUCK-#{System.unique_integer([:positive])}",
          status: "authorized",
          idempotency_key: Ecto.UUID.generate()
        })
        |> Repo.insert()

      # Manually set updated_at to 20 minutes ago
      Repo.update_all(
        from(i in P2PTransferIntent, where: i.id == ^stuck_intent.id),
        set: [updated_at: stuck_time]
      )

      # Run the worker
      assert :ok = perform_job(ReconciliationWorker, %{})

      # Stuck intent should now be failed
      stuck_intent = Repo.get!(P2PTransferIntent, stuck_intent.id)
      assert stuck_intent.status == "failed"
      assert stuck_intent.failure_reason =~ "stuck in authorized state"
    end

    test "does not affect recent authorized intents", %{sender: sender, recipient: recipient} do
      # Create an authorized intent from 5 minutes ago (within threshold)
      recent_time = DateTime.add(DateTime.utc_now(), -5, :minute)

      {:ok, recent_intent} =
        %P2PTransferIntent{}
        |> P2PTransferIntent.changeset(%{
          from_user_id: sender.id,
          to_user_id: recipient.id,
          amount_cents: 15_000,
          reference: "TEST-RECENT-#{System.unique_integer([:positive])}",
          status: "authorized",
          idempotency_key: Ecto.UUID.generate()
        })
        |> Repo.insert()

      Repo.update_all(
        from(i in P2PTransferIntent, where: i.id == ^recent_intent.id),
        set: [updated_at: recent_time]
      )

      # Run the worker
      assert :ok = perform_job(ReconciliationWorker, %{})

      # Recent intent should still be authorized
      recent_intent = Repo.get!(P2PTransferIntent, recent_intent.id)
      assert recent_intent.status == "authorized"
    end

    test "does not affect initiated intents", %{sender: sender, recipient: recipient} do
      # Create an old initiated intent
      old_time = DateTime.add(DateTime.utc_now(), -60, :minute)

      {:ok, initiated_intent} =
        %P2PTransferIntent{}
        |> P2PTransferIntent.changeset(%{
          from_user_id: sender.id,
          to_user_id: recipient.id,
          amount_cents: 20_000,
          reference: "TEST-INIT-#{System.unique_integer([:positive])}",
          status: "initiated",
          idempotency_key: Ecto.UUID.generate()
        })
        |> Repo.insert()

      Repo.update_all(
        from(i in P2PTransferIntent, where: i.id == ^initiated_intent.id),
        set: [updated_at: old_time]
      )

      # Run the worker
      assert :ok = perform_job(ReconciliationWorker, %{})

      # Initiated intent should still be initiated (ReconciliationWorker doesn't handle initiated)
      initiated_intent = Repo.get!(P2PTransferIntent, initiated_intent.id)
      assert initiated_intent.status == "initiated"
    end

    test "returns :ok when no issues found" do
      assert :ok = perform_job(ReconciliationWorker, %{})
    end
  end
end
