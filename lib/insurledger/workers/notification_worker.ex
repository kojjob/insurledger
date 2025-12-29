defmodule InsurLedger.Workers.NotificationWorker do
  @moduledoc """
  Handles asynchronous notification delivery for P2P transfers.

  This worker is triggered when transfers complete (or fail) to notify
  both sender and recipient. Notifications are delivered via:
  - Push notifications (future: APNS/FCM integration)
  - SMS (future: Twilio/Hubtel integration)
  - In-app notifications (stored in database)

  ## Notification Types
  - `transfer_sent` - Sender confirmation
  - `transfer_received` - Recipient notification
  - `transfer_failed` - Failure notification to sender
  - `transfer_pending` - Payment requires attention

  ## Delivery Guarantees
  - At-least-once delivery via Oban retry
  - Maximum 5 retry attempts with exponential backoff
  - Failed notifications logged for manual follow-up
  """
  use Oban.Worker,
    queue: :notifications,
    max_attempts: 5,
    priority: 2

  alias InsurLedger.Repo
  alias InsurLedger.P2P.P2PTransferIntent

  require Logger

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"type" => type, "intent_id" => intent_id} = args}) do
    Logger.info("[NotificationWorker] Processing #{type} notification for intent #{intent_id}")

    case Repo.get(P2PTransferIntent, intent_id) do
      nil ->
        Logger.error("[NotificationWorker] Intent #{intent_id} not found")
        {:discard, "Intent not found"}

      intent ->
        deliver_notification(type, intent, args)
    end
  end

  def perform(%Oban.Job{args: args}) do
    Logger.error("[NotificationWorker] Invalid job args: #{inspect(args)}")
    {:discard, "Invalid job arguments"}
  end

  # Delivers transfer sent confirmation to sender
  defp deliver_notification("transfer_sent", intent, _args) do
    Logger.info(
      "[NotificationWorker] Notifying sender #{intent.from_user_id}: " <>
        "Transfer of #{format_amount(intent.amount_cents)} sent successfully"
    )

    # TODO: Implement actual notification delivery
    # For now, we create an in-app notification record
    create_in_app_notification(
      intent.from_user_id,
      "Transfer Sent",
      "You sent #{format_amount(intent.amount_cents)} successfully. Reference: #{intent.reference}",
      %{intent_id: intent.id, type: "transfer_sent"}
    )

    :ok
  end

  # Delivers transfer received notification to recipient
  defp deliver_notification("transfer_received", intent, _args) do
    Logger.info(
      "[NotificationWorker] Notifying recipient #{intent.to_user_id}: " <>
        "Transfer of #{format_amount(intent.amount_cents)} received"
    )

    create_in_app_notification(
      intent.to_user_id,
      "Money Received",
      "You received #{format_amount(intent.amount_cents)}. Reference: #{intent.reference}",
      %{intent_id: intent.id, type: "transfer_received"}
    )

    :ok
  end

  # Notifies sender of transfer failure
  defp deliver_notification("transfer_failed", intent, _args) do
    Logger.info(
      "[NotificationWorker] Notifying sender #{intent.from_user_id}: " <>
        "Transfer failed - #{intent.failure_reason}"
    )

    create_in_app_notification(
      intent.from_user_id,
      "Transfer Failed",
      "Your transfer of #{format_amount(intent.amount_cents)} failed: #{intent.failure_reason}",
      %{intent_id: intent.id, type: "transfer_failed"}
    )

    :ok
  end

  # Notifies about pending action required
  defp deliver_notification("transfer_pending", intent, args) do
    message = Map.get(args, "message", "Action required for your pending transfer")

    Logger.info(
      "[NotificationWorker] Notifying sender #{intent.from_user_id}: " <>
        "Transfer pending action - #{message}"
    )

    create_in_app_notification(
      intent.from_user_id,
      "Transfer Pending",
      message,
      %{intent_id: intent.id, type: "transfer_pending"}
    )

    :ok
  end

  defp deliver_notification(unknown_type, _intent, _args) do
    Logger.error("[NotificationWorker] Unknown notification type: #{unknown_type}")
    {:discard, "Unknown notification type: #{unknown_type}"}
  end

  # Creates an in-app notification record
  # TODO: Create Notification schema and table for persistence
  defp create_in_app_notification(user_id, title, body, metadata) do
    Logger.debug(
      "[NotificationWorker] Creating in-app notification for user #{user_id}: " <>
        "#{title} - #{body}"
    )

    # For now, just log the notification
    # Future: Insert into notifications table
    # %Notification{
    #   user_id: user_id,
    #   title: title,
    #   body: body,
    #   metadata: metadata,
    #   read: false
    # }
    # |> Repo.insert()

    # Broadcast via PubSub for real-time delivery
    Phoenix.PubSub.broadcast(
      InsurLedger.PubSub,
      "user:#{user_id}:notifications",
      {:new_notification, %{title: title, body: body, metadata: metadata}}
    )

    :ok
  end

  # Formats amount in pesewas to display string
  defp format_amount(amount_pesewas) when is_integer(amount_pesewas) do
    cedis = div(amount_pesewas, 100)
    pesewas = rem(amount_pesewas, 100)
    "GH₵ #{cedis}.#{String.pad_leading(Integer.to_string(pesewas), 2, "0")}"
  end

  defp format_amount(amount), do: "GH₵ #{amount}"

  @doc """
  Enqueues a notification job for a transfer event.

  ## Examples

      NotificationWorker.notify_transfer_sent(intent)
      NotificationWorker.notify_transfer_received(intent)
      NotificationWorker.notify_transfer_failed(intent)
  """
  def notify_transfer_sent(%P2PTransferIntent{id: id}) do
    %{type: "transfer_sent", intent_id: id}
    |> __MODULE__.new()
    |> Oban.insert()
  end

  def notify_transfer_received(%P2PTransferIntent{id: id}) do
    %{type: "transfer_received", intent_id: id}
    |> __MODULE__.new()
    |> Oban.insert()
  end

  def notify_transfer_failed(%P2PTransferIntent{id: id}) do
    %{type: "transfer_failed", intent_id: id}
    |> __MODULE__.new()
    |> Oban.insert()
  end

  def notify_transfer_pending(%P2PTransferIntent{id: id}, message) do
    %{type: "transfer_pending", intent_id: id, message: message}
    |> __MODULE__.new()
    |> Oban.insert()
  end
end
