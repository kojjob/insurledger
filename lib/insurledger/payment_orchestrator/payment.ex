defmodule InsurLedger.PaymentOrchestrator.Payment do
  @moduledoc """
  Schema for tracking payment intents and their status.

  Payments flow through the following statuses:
  - `:pending` - Payment initiated, waiting for rail response
  - `:processing` - Payment being processed by rail
  - `:completed` - Payment successfully completed
  - `:failed` - Payment failed
  - `:cancelled` - Payment cancelled by user or system
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @payment_types [:domestic, :cross_border]
  @payment_rails [:ghipss, :papss]
  @payment_statuses [:pending, :processing, :completed, :failed, :cancelled]

  schema "payments" do
    field :type, Ecto.Enum, values: @payment_types
    field :rail, Ecto.Enum, values: @payment_rails
    field :status, Ecto.Enum, values: @payment_statuses, default: :pending

    field :amount, :integer
    field :currency, :string, default: "GHS"

    field :source_phone, :string
    field :destination_phone, :string
    field :destination_country, :string

    field :description, :string
    field :reference, :string
    field :external_reference, :string
    field :idempotency_key, :string

    field :error_code, :string
    field :error_message, :string

    # FX fields for cross-border
    field :fx_rate, :decimal
    field :destination_amount, :integer
    field :destination_currency, :string

    field :completed_at, :utc_datetime
    field :failed_at, :utc_datetime

    timestamps(type: :utc_datetime)
  end

  @doc """
  Changeset for creating a new payment.
  """
  def changeset(payment, attrs) do
    payment
    |> cast(attrs, [
      :type, :rail, :amount, :currency, :source_phone, :destination_phone,
      :destination_country, :description, :idempotency_key, :status
    ])
    |> validate_required([:type, :rail, :amount, :source_phone, :destination_phone])
    |> validate_number(:amount, greater_than: 0)
    |> validate_inclusion(:type, @payment_types)
    |> validate_inclusion(:rail, @payment_rails)
    |> unique_constraint(:idempotency_key)
  end

  @doc """
  Changeset for updating payment reference.
  """
  def reference_changeset(payment, attrs) do
    payment
    |> cast(attrs, [:reference, :external_reference])
    |> validate_required([:reference])
    |> unique_constraint(:reference)
  end

  @doc """
  Changeset for updating payment status.
  """
  def status_changeset(payment, attrs) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    payment
    |> cast(attrs, [:status, :error_code, :error_message, :external_reference, :fx_rate, :destination_amount])
    |> maybe_set_timestamp(attrs.status, now)
  end

  defp maybe_set_timestamp(changeset, :completed, now) do
    put_change(changeset, :completed_at, now)
  end

  defp maybe_set_timestamp(changeset, :failed, now) do
    put_change(changeset, :failed_at, now)
  end

  defp maybe_set_timestamp(changeset, _, _now), do: changeset
end
