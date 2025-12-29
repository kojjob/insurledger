defmodule InsurLedger.Audit.Log do
  @moduledoc """
  Immutable audit log entry for sensitive operations.

  Audit logs capture a complete record of who did what, when, and with what result.
  They are immutable (no updated_at) and should never be deleted in production.

  ## Actor Types
  - "user" - End user action
  - "system" - Automated system action
  - "admin" - Admin panel action
  - "api" - API key action

  ## Action Format
  Uses dot notation: "{resource}.{verb}" e.g., "payment.initiated", "user.login"

  ## Result Types
  - "success" - Action completed successfully
  - "failure" - Action failed (with failure_reason)
  - "blocked" - Action was blocked by risk rules
  """
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @actor_types ~w(user system admin api)
  @result_types ~w(success failure blocked)

  schema "audit_logs" do
    # Who performed the action
    field :actor_type, :string
    field :actor_id, :binary_id
    field :actor_ip, :string

    # What action was performed
    field :action, :string
    field :resource_type, :string
    field :resource_id, :binary_id

    # Context and metadata
    field :metadata, :map, default: %{}
    field :device_fingerprint, :string
    field :session_id, :binary_id

    # Risk-related fields
    field :risk_score, :float
    field :risk_flags, {:array, :string}, default: []

    # Outcome
    field :result, :string
    field :failure_reason, :string

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end

  @doc """
  Creates a changeset for a new audit log entry.
  """
  def changeset(log \\ %__MODULE__{}, attrs) do
    log
    |> cast(attrs, [
      :actor_type, :actor_id, :actor_ip,
      :action, :resource_type, :resource_id,
      :metadata, :device_fingerprint, :session_id,
      :risk_score, :risk_flags,
      :result, :failure_reason
    ])
    |> validate_required([:actor_type, :action, :resource_type, :result])
    |> validate_inclusion(:actor_type, @actor_types)
    |> validate_inclusion(:result, @result_types)
    |> validate_action_format()
    |> validate_failure_reason()
  end

  # Validates action uses dot notation
  defp validate_action_format(changeset) do
    validate_format(changeset, :action, ~r/^[a-z_]+\.[a-z_]+$/,
      message: "must use dot notation (e.g., payment.initiated)"
    )
  end

  # Ensures failure_reason is present when result is "failure" or "blocked"
  defp validate_failure_reason(changeset) do
    result = get_field(changeset, :result)

    if result in ["failure", "blocked"] do
      validate_required(changeset, [:failure_reason])
    else
      changeset
    end
  end

  # Convenience functions for querying

  @doc "Returns actor types that are allowed."
  def actor_types, do: @actor_types

  @doc "Returns result types that are allowed."
  def result_types, do: @result_types
end
