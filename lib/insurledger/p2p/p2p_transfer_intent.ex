defmodule InsurLedger.P2P.P2PTransferIntent do
  @moduledoc """
  Schema for P2P transfer intents.

  Implements a two-phase commit pattern:
  1. Intent is created (initiated) - validates and reserves
  2. Intent is confirmed (authorized -> committed) - executes atomically

  Idempotency is enforced via unique constraint on (from_user_id, idempotency_key).
  """
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @statuses ~w(initiated authorized committed failed canceled expired)

  @type t :: %__MODULE__{
          id: binary() | nil,
          from_user_id: binary() | nil,
          to_user_id: binary() | nil,
          amount_cents: integer() | nil,
          currency: String.t(),
          reference: String.t() | nil,
          idempotency_key: String.t() | nil,
          status: String.t(),
          failure_reason: String.t() | nil,
          inserted_at: DateTime.t() | nil,
          updated_at: DateTime.t() | nil
        }

  schema "p2p_transfer_intents" do
    field :from_user_id, :binary_id
    field :to_user_id, :binary_id
    field :amount_cents, :integer
    field :currency, :string, default: "GHS"
    field :reference, :string
    field :idempotency_key, :string
    field :status, :string, default: "initiated"
    field :failure_reason, :string

    timestamps(type: :utc_datetime_usec)
  end

  @required_fields ~w(from_user_id to_user_id amount_cents idempotency_key)a
  @optional_fields ~w(currency reference status failure_reason)a

  def changeset(intent, attrs) do
    intent
    |> cast(attrs, @required_fields ++ @optional_fields)
    |> validate_required(@required_fields)
    |> validate_number(:amount_cents, greater_than: 0)
    |> validate_inclusion(:status, @statuses)
    |> validate_different_users()
    |> unique_constraint([:from_user_id, :idempotency_key])
  end

  defp validate_different_users(changeset) do
    from = get_field(changeset, :from_user_id)
    to = get_field(changeset, :to_user_id)

    if from && to && from == to do
      add_error(changeset, :to_user_id, "cannot transfer to yourself")
    else
      changeset
    end
  end

  @doc """
  Changeset for transitioning to authorized status.
  """
  def authorize_changeset(intent) do
    intent
    |> change(status: "authorized")
    |> validate_status_transition(intent.status, "authorized")
  end

  @doc """
  Changeset for transitioning to committed status.
  """
  def commit_changeset(intent) do
    intent
    |> change(status: "committed")
    |> validate_status_transition(intent.status, "committed")
  end

  @doc """
  Changeset for transitioning to failed status.
  """
  def fail_changeset(intent, reason) do
    intent
    |> change(status: "failed", failure_reason: reason)
  end

  @doc """
  Changeset for transitioning to canceled status.
  """
  def cancel_changeset(intent) do
    intent
    |> change(status: "canceled")
    |> validate_status_transition(intent.status, "canceled")
  end

  defp validate_status_transition(changeset, from, to) do
    valid_transitions = %{
      "initiated" => ~w(authorized failed canceled expired),
      "authorized" => ~w(committed failed canceled)
    }

    allowed = Map.get(valid_transitions, from, [])

    if to in allowed do
      changeset
    else
      add_error(changeset, :status, "cannot transition from #{from} to #{to}")
    end
  end

  def statuses, do: @statuses
end
