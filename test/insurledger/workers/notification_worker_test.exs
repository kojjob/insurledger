defmodule InsurLedger.Workers.NotificationWorkerTest do
  use InsurLedger.DataCase, async: true
  use Oban.Testing, repo: InsurLedger.Repo

  alias InsurLedger.Workers.NotificationWorker
  alias InsurLedger.P2P.P2PTransferIntent
  alias InsurLedger.Repo

  import InsurLedger.AccountsFixtures

  describe "perform/1" do
    setup do
      sender = user_fixture()
      recipient = user_fixture()

      {:ok, intent} =
        %P2PTransferIntent{}
        |> P2PTransferIntent.changeset(%{
          from_user_id: sender.id,
          to_user_id: recipient.id,
          amount_cents: 10_000,
          reference: "TEST-NOTIF-#{System.unique_integer([:positive])}",
          status: "committed",
          idempotency_key: Ecto.UUID.generate()
        })
        |> Repo.insert()

      {:ok, sender: sender, recipient: recipient, intent: intent}
    end

    test "delivers transfer_sent notification", %{intent: intent} do
      assert :ok =
               perform_job(NotificationWorker, %{
                 "type" => "transfer_sent",
                 "intent_id" => intent.id
               })
    end

    test "delivers transfer_received notification", %{intent: intent} do
      assert :ok =
               perform_job(NotificationWorker, %{
                 "type" => "transfer_received",
                 "intent_id" => intent.id
               })
    end

    test "delivers transfer_failed notification", %{intent: intent} do
      # Update intent to failed status with reason
      intent
      |> Ecto.Changeset.change(%{status: "failed", failure_reason: "Test failure"})
      |> Repo.update!()

      assert :ok =
               perform_job(NotificationWorker, %{
                 "type" => "transfer_failed",
                 "intent_id" => intent.id
               })
    end

    test "delivers transfer_pending notification with custom message", %{intent: intent} do
      assert :ok =
               perform_job(NotificationWorker, %{
                 "type" => "transfer_pending",
                 "intent_id" => intent.id,
                 "message" => "Please verify your PIN to complete transfer"
               })
    end

    test "discards job when intent not found" do
      non_existent_id = Ecto.UUID.generate()

      assert {:discard, "Intent not found"} =
               perform_job(NotificationWorker, %{
                 "type" => "transfer_sent",
                 "intent_id" => non_existent_id
               })
    end

    test "discards job with unknown notification type", %{intent: intent} do
      assert {:discard, "Unknown notification type: invalid_type"} =
               perform_job(NotificationWorker, %{
                 "type" => "invalid_type",
                 "intent_id" => intent.id
               })
    end

    test "discards job with invalid arguments" do
      assert {:discard, "Invalid job arguments"} =
               perform_job(NotificationWorker, %{"invalid" => "args"})
    end
  end

  describe "helper functions" do
    setup do
      sender = user_fixture()
      recipient = user_fixture()

      {:ok, intent} =
        %P2PTransferIntent{}
        |> P2PTransferIntent.changeset(%{
          from_user_id: sender.id,
          to_user_id: recipient.id,
          amount_cents: 25_000,
          reference: "TEST-HELPER-#{System.unique_integer([:positive])}",
          status: "committed",
          idempotency_key: Ecto.UUID.generate()
        })
        |> Repo.insert()

      {:ok, intent: intent}
    end

    test "notify_transfer_sent/1 enqueues notification job", %{intent: intent} do
      assert {:ok, %Oban.Job{}} = NotificationWorker.notify_transfer_sent(intent)

      assert_enqueued(
        worker: NotificationWorker,
        args: %{type: "transfer_sent", intent_id: intent.id}
      )
    end

    test "notify_transfer_received/1 enqueues notification job", %{intent: intent} do
      assert {:ok, %Oban.Job{}} = NotificationWorker.notify_transfer_received(intent)

      assert_enqueued(
        worker: NotificationWorker,
        args: %{type: "transfer_received", intent_id: intent.id}
      )
    end

    test "notify_transfer_failed/1 enqueues notification job", %{intent: intent} do
      assert {:ok, %Oban.Job{}} = NotificationWorker.notify_transfer_failed(intent)

      assert_enqueued(
        worker: NotificationWorker,
        args: %{type: "transfer_failed", intent_id: intent.id}
      )
    end

    test "notify_transfer_pending/2 enqueues notification job with message", %{intent: intent} do
      message = "Custom pending message"
      assert {:ok, %Oban.Job{}} = NotificationWorker.notify_transfer_pending(intent, message)

      assert_enqueued(
        worker: NotificationWorker,
        args: %{type: "transfer_pending", intent_id: intent.id, message: message}
      )
    end
  end
end
