defmodule InsurLedger.Accounts.Device do
  @moduledoc """
  Represents a mobile device bound to a user account.

  Device binding is a critical security feature for mobile money:
  - Only bound devices can perform transactions
  - Primary device has special privileges
  - Device changes require re-verification
  - Revoked devices cannot create new sessions

  Device types:
  - ios: Apple iOS devices
  - android: Android devices
  - web: Web browser (limited functionality)
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @device_types [:ios, :android, :web]
  @device_statuses [:active, :revoked]

  schema "devices" do
    field :device_id, :string
    field :device_name, :string
    field :device_type, Ecto.Enum, values: @device_types
    field :push_token, :string

    field :is_primary, :boolean, default: false
    field :status, Ecto.Enum, values: @device_statuses, default: :active

    field :bound_at, :utc_datetime
    field :last_seen_at, :utc_datetime

    belongs_to :user, InsurLedger.Accounts.User
    has_many :sessions, InsurLedger.Accounts.Session

    timestamps(type: :utc_datetime)
  end

  @doc """
  Changeset for binding a new device to a user.
  """
  def bind_changeset(device, user, attrs, is_primary \\ false) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    device
    |> cast(attrs, [:device_id, :device_name, :device_type, :push_token])
    |> validate_required([:device_id, :device_name, :device_type])
    |> validate_inclusion(:device_type, @device_types)
    |> put_change(:user_id, user.id)
    |> put_change(:is_primary, is_primary)
    |> put_change(:bound_at, now)
    |> put_change(:last_seen_at, now)
    |> unique_constraint(:device_id,
      name: :devices_user_id_device_id_index,
      message: "has already been registered"
    )
  end

  @doc """
  Changeset for updating push token.
  """
  def push_token_changeset(device, push_token) do
    change(device, push_token: push_token)
  end

  @doc """
  Changeset for setting as primary device.
  """
  def primary_changeset(device, is_primary) do
    change(device, is_primary: is_primary)
  end

  @doc """
  Changeset for updating last seen timestamp.
  """
  def last_seen_changeset(device) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)
    change(device, last_seen_at: now)
  end

  @doc """
  Changeset for revoking a device.
  """
  def revoke_changeset(device) do
    change(device, status: :revoked, is_primary: false)
  end

  @doc """
  Returns true if device is active.
  """
  def active?(%__MODULE__{status: :active}), do: true
  def active?(_), do: false

  @doc """
  Returns true if device is the primary device.
  """
  def primary?(%__MODULE__{is_primary: true}), do: true
  def primary?(_), do: false
end
