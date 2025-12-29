defmodule InsurLedger.Risk.BlockedEntity do
  @moduledoc """
  Blocklist for fraud prevention.

  Tracks blocked phones, devices, IPs, and users.

  ## Entity Types

  - "phone" - Blocked phone number
  - "device" - Blocked device fingerprint
  - "ip" - Blocked IP address
  - "user" - Blocked user ID

  ## Expiration

  Blocks can be permanent (expires_at: nil) or temporary.
  Temporary blocks are automatically lifted when expires_at passes.
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias InsurLedger.Accounts.User

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @entity_types ~w(phone device ip user)

  schema "blocked_entities" do
    field :entity_type, :string
    field :entity_value, :string
    field :reason, :string
    field :expires_at, :utc_datetime

    # The admin who created this block (optional)
    belongs_to :blocker, User, foreign_key: :blocked_by

    timestamps(type: :utc_datetime_usec)
  end

  @doc """
  Creates a changeset for a blocked entity.
  """
  def changeset(entity \\ %__MODULE__{}, attrs) do
    entity
    |> cast(attrs, [:entity_type, :entity_value, :reason, :blocked_by, :expires_at])
    |> validate_required([:entity_type, :entity_value, :reason])
    |> validate_inclusion(:entity_type, @entity_types)
    |> validate_entity_value_format()
    |> validate_expires_in_future()
    |> unique_constraint([:entity_type, :entity_value])
    |> foreign_key_constraint(:blocked_by)
  end

  # Validates entity_value format based on entity_type
  defp validate_entity_value_format(changeset) do
    entity_type = get_field(changeset, :entity_type)
    entity_value = get_field(changeset, :entity_value)

    if entity_type && entity_value do
      case entity_type do
        "phone" ->
          validate_format(changeset, :entity_value, ~r/^\+?\d{10,15}$/,
            message: "must be a valid phone number"
          )

        "ip" ->
          # Simple IPv4/IPv6 validation
          if valid_ip?(entity_value) do
            changeset
          else
            add_error(changeset, :entity_value, "must be a valid IP address")
          end

        "device" ->
          # Device fingerprint should be non-empty string
          validate_length(changeset, :entity_value, min: 8, max: 255)

        "user" ->
          # User ID should be a valid UUID
          case Ecto.UUID.cast(entity_value) do
            {:ok, _} -> changeset
            :error -> add_error(changeset, :entity_value, "must be a valid UUID")
          end

        _ ->
          changeset
      end
    else
      changeset
    end
  end

  # Simple IP validation
  defp valid_ip?(ip) do
    case :inet.parse_address(String.to_charlist(ip)) do
      {:ok, _} -> true
      {:error, _} -> false
    end
  end

  # Validates expires_at is in the future if provided
  defp validate_expires_in_future(changeset) do
    expires_at = get_field(changeset, :expires_at)

    if expires_at && DateTime.compare(expires_at, DateTime.utc_now()) != :gt do
      add_error(changeset, :expires_at, "must be in the future")
    else
      changeset
    end
  end

  @doc """
  Checks if the block has expired.
  """
  def expired?(%__MODULE__{expires_at: nil}), do: false
  def expired?(%__MODULE__{expires_at: expires_at}) do
    DateTime.compare(DateTime.utc_now(), expires_at) == :gt
  end

  @doc """
  Checks if the block is currently active (not expired).
  """
  def active?(%__MODULE__{} = entity) do
    not expired?(entity)
  end

  @doc "Returns valid entity types."
  def entity_types, do: @entity_types

  @doc """
  Creates a temporary block that expires after the given duration.

  ## Examples

      iex> expires_in(24, :hours)
      ~U[2024-12-25 06:00:00Z]  # 24 hours from now
  """
  def expires_in(amount, unit) when unit in [:hours, :days, :weeks] do
    seconds = case unit do
      :hours -> amount * 3600
      :days -> amount * 86400
      :weeks -> amount * 604_800
    end

    DateTime.utc_now()
    |> DateTime.add(seconds, :second)
    |> DateTime.truncate(:second)
  end
end
