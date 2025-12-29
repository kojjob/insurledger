defmodule InsurLedger.Webhooks.WebhookDelivery do
  @moduledoc """
  Schema for tracking webhook delivery attempts.

  Each delivery tracks:
  - The payload being sent
  - Number of attempts and their results
  - HTTP response details for debugging
  - Retry scheduling with exponential backoff

  ## Delivery States

  - `pending` - Initial state, waiting to be processed
  - `delivered` - Successfully delivered (2xx response)
  - `retrying` - Failed but will retry
  - `failed` - Exhausted all retry attempts
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias InsurLedger.Webhooks.WebhookEndpoint

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @statuses ~w(pending delivered retrying failed)

  schema "webhook_deliveries" do
    field :event_type, :string
    field :event_id, :binary_id
    field :payload, :map

    field :status, :string, default: "pending"
    field :attempts, :integer, default: 0
    field :max_attempts, :integer, default: 5

    # Response tracking
    field :response_status, :integer
    field :response_body, :string
    field :response_headers, :map
    field :error_message, :string

    # Timing
    field :last_attempt_at, :utc_datetime_usec
    field :next_retry_at, :utc_datetime_usec
    field :completed_at, :utc_datetime_usec

    belongs_to :webhook_endpoint, WebhookEndpoint

    timestamps(type: :utc_datetime_usec)
  end

  @doc """
  Creates a changeset for a new webhook delivery.
  """
  def changeset(delivery \\ %__MODULE__{}, attrs) do
    delivery
    |> cast(attrs, [:webhook_endpoint_id, :event_type, :event_id, :payload, :max_attempts])
    |> validate_required([:webhook_endpoint_id, :event_type, :event_id, :payload])
    |> validate_inclusion(:status, @statuses)
    |> foreign_key_constraint(:webhook_endpoint_id)
  end

  @doc """
  Records a successful delivery.
  """
  def delivered_changeset(delivery) do
    now = DateTime.utc_now()

    delivery
    |> change(%{
      status: "delivered",
      attempts: delivery.attempts + 1,
      last_attempt_at: now,
      completed_at: now,
      next_retry_at: nil
    })
  end

  @doc """
  Records a delivery attempt with response details.
  """
  def attempt_changeset(delivery, response_attrs) do
    now = DateTime.utc_now()
    new_attempts = delivery.attempts + 1

    base_changes = %{
      attempts: new_attempts,
      last_attempt_at: now,
      response_status: response_attrs[:status],
      response_body: truncate_body(response_attrs[:body]),
      response_headers: response_attrs[:headers],
      error_message: response_attrs[:error]
    }

    # Determine if this was successful
    is_success = response_attrs[:status] && response_attrs[:status] >= 200 && response_attrs[:status] < 300

    changes =
      cond do
        is_success ->
          Map.merge(base_changes, %{
            status: "delivered",
            completed_at: now,
            next_retry_at: nil
          })

        new_attempts >= delivery.max_attempts ->
          Map.merge(base_changes, %{
            status: "failed",
            completed_at: now,
            next_retry_at: nil
          })

        true ->
          Map.merge(base_changes, %{
            status: "retrying",
            next_retry_at: calculate_next_retry(new_attempts)
          })
      end

    change(delivery, changes)
  end

  @doc """
  Marks the delivery as permanently failed.
  """
  def fail_changeset(delivery, reason) do
    change(delivery, %{
      status: "failed",
      error_message: reason,
      completed_at: DateTime.utc_now(),
      next_retry_at: nil
    })
  end

  @doc """
  Calculates next retry time using exponential backoff with jitter.

  Retry delays:
  - Attempt 1: ~30 seconds
  - Attempt 2: ~2 minutes
  - Attempt 3: ~8 minutes
  - Attempt 4: ~30 minutes
  - Attempt 5: ~2 hours
  """
  def calculate_next_retry(attempt) do
    # Exponential backoff: 30s * 4^(attempt-1)
    base_delay = 30 * :math.pow(4, attempt - 1)
    # Add jitter: ±20%
    jitter = base_delay * 0.2 * (:rand.uniform() - 0.5) * 2
    delay_seconds = round(base_delay + jitter)
    # Cap at 4 hours
    delay_seconds = min(delay_seconds, 4 * 60 * 60)

    DateTime.utc_now()
    |> DateTime.add(delay_seconds, :second)
  end

  @doc """
  Checks if the delivery can be retried.
  """
  def retriable?(%__MODULE__{status: status, attempts: attempts, max_attempts: max}) do
    status in ["pending", "retrying"] and attempts < max
  end

  @doc """
  Checks if the delivery is complete (either success or permanent failure).
  """
  def complete?(%__MODULE__{status: status}) do
    status in ["delivered", "failed"]
  end

  # Truncate response body to prevent storing huge payloads
  # Handle both strings and decoded JSON maps/lists from Req
  defp truncate_body(nil), do: nil
  defp truncate_body(body) when is_map(body) or is_list(body) do
    body |> Jason.encode!() |> truncate_body()
  end
  defp truncate_body(body) when is_binary(body) and byte_size(body) > 4000 do
    String.slice(body, 0, 4000) <> "... [truncated]"
  end
  defp truncate_body(body) when is_binary(body), do: body
  defp truncate_body(body), do: inspect(body)

  @doc "Returns valid statuses."
  def statuses, do: @statuses
end
