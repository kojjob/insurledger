defmodule InsurLedger.Workers.ExpireIntentsWorkerTest do
  use InsurLedger.DataCase, async: true
  use Oban.Testing, repo: InsurLedger.Repo

  alias InsurLedger.Workers.ExpireIntentsWorker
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

    test "expires initiated intents older than 5 minutes", %{sender: sender, recipient: recipient} do
      # Create an old initiated intent (6 minutes ago)
      old_time = DateTime.add(DateTime.utc_now(), -6, :minute)

      {:ok, old_intent} =
        %P2PTransferIntent{}
        |> P2PTransferIntent.changeset(%{
          from_user_id: sender.id,
          to_user_id: recipient.id,
          amount_cents: 10_000,
          reference: "TEST-OLD-#{System.unique_integer([:positive])}",
          status: "initiated",
          idempotency_key: Ecto.UUID.generate()
        })
        |> Repo.insert()

      # Manually set inserted_at to 6 minutes ago
      Repo.update_all(
        from(i in P2PTransferIntent, where: i.id == ^old_intent.id),
        set: [inserted_at: old_time]
      )

      # Create a fresh initiated intent (1 minute ago)
      {:ok, fresh_intent} =
        %P2PTransferIntent{}
        |> P2PTransferIntent.changeset(%{
          from_user_id: sender.id,
          to_user_id: recipient.id,
          amount_cents: 5_000,
          reference: "TEST-FRESH-#{System.unique_integer([:positive])}",
          status: "initiated",
          idempotency_key: Ecto.UUID.generate()
        })
        |> Repo.insert()

      # Run the worker
      assert :ok = perform_job(ExpireIntentsWorker, %{})

      # Old intent should be expired
      old_intent = Repo.get!(P2PTransferIntent, old_intent.id)
      assert old_intent.status == "expired"
      assert old_intent.failure_reason =~ "expired"

      # Fresh intent should still be initiated
      fresh_intent = Repo.get!(P2PTransferIntent, fresh_intent.id)
      assert fresh_intent.status == "initiated"
    end

    test "expires authorized intents older than 30 minutes", %{sender: sender, recipient: recipient} do
      # Create an old authorized intent (35 minutes ago)
      old_time = DateTime.add(DateTime.utc_now(), -35, :minute)

      {:ok, old_intent} =
        %P2PTransferIntent{}
        |> P2PTransferIntent.changeset(%{
          from_user_id: sender.id,
          to_user_id: recipient.id,
          amount_cents: 20_000,
          reference: "TEST-AUTH-OLD-#{System.unique_integer([:positive])}",
          status: "authorized",
          idempotency_key: Ecto.UUID.generate()
        })
        |> Repo.insert()

      # Manually set updated_at to 35 minutes ago
      Repo.update_all(
        from(i in P2PTransferIntent, where: i.id == ^old_intent.id),
        set: [updated_at: old_time]
      )

      # Create a fresh authorized intent (10 minutes ago)
      fresh_time = DateTime.add(DateTime.utc_now(), -10, :minute)

      {:ok, fresh_intent} =
        %P2PTransferIntent{}
        |> P2PTransferIntent.changeset(%{
          from_user_id: sender.id,
          to_user_id: recipient.id,
          amount_cents: 15_000,
          reference: "TEST-AUTH-FRESH-#{System.unique_integer([:positive])}",
          status: "authorized",
          idempotency_key: Ecto.UUID.generate()
        })
        |> Repo.insert()

      Repo.update_all(
        from(i in P2PTransferIntent, where: i.id == ^fresh_intent.id),
        set: [updated_at: fresh_time]
      )

      # Run the worker
      assert :ok = perform_job(ExpireIntentsWorker, %{})

      # Old authorized intent should be expired
      old_intent = Repo.get!(P2PTransferIntent, old_intent.id)
      assert old_intent.status == "expired"
      assert old_intent.failure_reason =~ "30 minutes"

      # Fresh authorized intent should still be authorized
      fresh_intent = Repo.get!(P2PTransferIntent, fresh_intent.id)
      assert fresh_intent.status == "authorized"
    end

    test "does not affect committed or failed intents", %{sender: sender, recipient: recipient} do
      old_time = DateTime.add(DateTime.utc_now(), -60, :minute)

      # Create committed intent
      {:ok, committed_intent} =
        %P2PTransferIntent{}
        |> P2PTransferIntent.changeset(%{
          from_user_id: sender.id,
          to_user_id: recipient.id,
          amount_cents: 30_000,
          reference: "TEST-COMMITTED-#{System.unique_integer([:positive])}",
          status: "committed",
          idempotency_key: Ecto.UUID.generate()
        })
        |> Repo.insert()

      Repo.update_all(
        from(i in P2PTransferIntent, where: i.id == ^committed_intent.id),
        set: [inserted_at: old_time, updated_at: old_time]
      )

      # Create failed intent
      {:ok, failed_intent} =
        %P2PTransferIntent{}
        |> P2PTransferIntent.changeset(%{
          from_user_id: sender.id,
          to_user_id: recipient.id,
          amount_cents: 25_000,
          reference: "TEST-FAILED-#{System.unique_integer([:positive])}",
          status: "failed",
          failure_reason: "Original failure reason",
          idempotency_key: Ecto.UUID.generate()
        })
        |> Repo.insert()

      Repo.update_all(
        from(i in P2PTransferIntent, where: i.id == ^failed_intent.id),
        set: [inserted_at: old_time, updated_at: old_time]
      )

      # Run the worker
      assert :ok = perform_job(ExpireIntentsWorker, %{})

      # Committed intent should still be committed
      committed_intent = Repo.get!(P2PTransferIntent, committed_intent.id)
      assert committed_intent.status == "committed"

      # Failed intent should still be failed with original reason
      failed_intent = Repo.get!(P2PTransferIntent, failed_intent.id)
      assert failed_intent.status == "failed"
      assert failed_intent.failure_reason == "Original failure reason"
    end

    test "returns :ok when no intents to expire" do
      assert :ok = perform_job(ExpireIntentsWorker, %{})
    end
  end
end
