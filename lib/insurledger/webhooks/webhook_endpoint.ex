defmodule InsurLedger.Webhooks.WebhookEndpoint do
  @moduledoc """
  Schema for merchant webhook endpoint configuration.

  Merchants can register webhook endpoints to receive HTTP callbacks
  when payment events occur (e.g., payment.completed, payment.failed).

  ## Event Types

  - `payment.completed` - Payment successfully processed
  - `payment.failed` - Payment failed
  - `payment.refunded` - Payment was refunded
  - `terminal.created` - New terminal registered
  - `settlement.completed` - Settlement batch completed

  ## Security

  Each endpoint has a unique secret used to sign payloads.
  Merchants should verify the signature on incoming webhooks.
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias InsurLedger.Merchants.Merchant
  alias InsurLedger.Webhooks.WebhookDelivery

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @valid_events ~w(
    payment.completed
    payment.failed
    payment.refunded
    terminal.created
    settlement.completed
  )

  schema "webhook_endpoints" do
    field :url, :string
    field :secret, :string
    field :description, :string
    field :enabled, :boolean, default: true
    field :events, {:array, :string}, default: []

    # Health tracking
    field :consecutive_failures, :integer, default: 0
    field :disabled_at, :utc_datetime_usec
    field :last_success_at, :utc_datetime_usec
    field :last_failure_at, :utc_datetime_usec

    belongs_to :merchant, Merchant
    has_many :deliveries, WebhookDelivery

    timestamps(type: :utc_datetime_usec)
  end

  @doc """
  Creates a changeset for a new webhook endpoint.
  Generates a secret automatically if not provided.
  """
  def changeset(endpoint \\ %__MODULE__{}, attrs) do
    endpoint
    |> cast(attrs, [:merchant_id, :url, :secret, :description, :enabled, :events])
    |> validate_required([:merchant_id, :url])
    |> validate_url(:url)
    |> validate_events(:events)
    |> validate_events_not_empty()
    |> maybe_generate_secret()
    |> foreign_key_constraint(:merchant_id)
  end

  @doc """
  Updates an existing webhook endpoint.
  """
  def update_changeset(endpoint, attrs) do
    endpoint
    |> cast(attrs, [:url, :description, :enabled, :events])
    |> validate_url(:url)
    |> validate_events(:events)
  end

  @doc """
  Records a successful delivery.
  """
  def success_changeset(endpoint) do
    endpoint
    |> change(%{
      consecutive_failures: 0,
      last_success_at: DateTime.utc_now(),
      enabled: true,
      disabled_at: nil
    })
  end

  @doc """
  Records a failed delivery and potentially disables the endpoint.
  Disables after 10 consecutive failures.
  """
  def failure_changeset(endpoint) do
    new_failures = endpoint.consecutive_failures + 1
    should_disable = new_failures >= 10

    changes = %{
      consecutive_failures: new_failures,
      last_failure_at: DateTime.utc_now()
    }

    changes =
      if should_disable do
        Map.merge(changes, %{enabled: false, disabled_at: DateTime.utc_now()})
      else
        changes
      end

    change(endpoint, changes)
  end

  @doc """
  Re-enables a disabled endpoint.
  """
  def enable_changeset(endpoint) do
    change(endpoint, %{
      enabled: true,
      disabled_at: nil,
      consecutive_failures: 0
    })
  end

  # Validates URL format
  defp validate_url(changeset, field) do
    validate_change(changeset, field, fn _, url ->
      case URI.parse(url) do
        %URI{scheme: scheme, host: host} when scheme in ["https", "http"] and not is_nil(host) ->
          # In production, should require HTTPS
          []

        _ ->
          [{field, "must be a valid HTTP(S) URL"}]
      end
    end)
  end

  # Validates event types
  defp validate_events(changeset, field) do
    validate_change(changeset, field, fn _, events ->
      invalid = Enum.reject(events, &(&1 in @valid_events))

      if Enum.empty?(invalid) do
        []
      else
        [{field, "contains invalid events: #{Enum.join(invalid, ", ")}"}]
      end
    end)
  end

  # Validates that at least one event is subscribed
  # Uses get_field to check actual value, not just changes
  defp validate_events_not_empty(changeset) do
    events = get_field(changeset, :events) || []

    if Enum.empty?(events) do
      add_error(changeset, :events, "must have at least one event")
    else
      changeset
    end
  end

  # Generates a random secret if not provided
  defp maybe_generate_secret(changeset) do
    case get_field(changeset, :secret) do
      nil -> put_change(changeset, :secret, generate_secret())
      "" -> put_change(changeset, :secret, generate_secret())
      _ -> changeset
    end
  end

  defp generate_secret do
    :crypto.strong_rand_bytes(32)
    |> Base.url_encode64(padding: false)
  end

  @doc "Returns valid event types."
  def valid_events, do: @valid_events

  @doc "Checks if endpoint is subscribed to a given event type."
  def subscribed_to?(%__MODULE__{events: events}, event_type) do
    event_type in events
  end
end
