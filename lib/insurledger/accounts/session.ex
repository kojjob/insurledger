defmodule InsurLedger.Accounts.Session do
  @moduledoc """
  Represents an authenticated session for a user on a specific device.

  Sessions are the security boundary for mobile money:
  - Each session is bound to a specific device
  - Sessions can be revoked individually or in bulk
  - Token JTI enables efficient JWT revocation checks
  - Expired sessions are retained for audit purposes

  Session lifecycle:
  - Created on successful PIN authentication
  - Expires after configured duration (default 30 days)
  - Can be revoked by user, admin, or security system
  - Revoked sessions cannot be used for new requests
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  # Default session duration: 30 days
  @default_session_duration_days 30

  schema "sessions" do
    field :token_jti, :string
    field :expires_at, :utc_datetime
    field :revoked_at, :utc_datetime

    belongs_to :user, InsurLedger.Accounts.User
    belongs_to :device, InsurLedger.Accounts.Device

    timestamps(type: :utc_datetime)
  end

  @doc """
  Changeset for creating a new session.
  """
  def create_changeset(session, user, device, attrs \\ %{}) do
    attrs = if is_list(attrs), do: Map.new(attrs), else: attrs
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    expires_at =
      cond do
        attrs[:expires_at] ->
          attrs[:expires_at]

        attrs[:expires_in] ->
          DateTime.add(now, attrs[:expires_in], :second)

        true ->
          DateTime.add(now, @default_session_duration_days * 24 * 60 * 60, :second)
      end

    token_jti = attrs[:token_jti] || generate_jti()

    session
    |> cast(attrs, [])
    |> put_change(:user_id, user.id)
    |> put_change(:device_id, device.id)
    |> put_change(:token_jti, token_jti)
    |> put_change(:expires_at, expires_at)
    |> validate_required([:user_id, :device_id, :token_jti, :expires_at])
    |> unique_constraint(:token_jti)
  end

  @doc """
  Changeset for revoking a session.
  """
  def revoke_changeset(session) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)
    change(session, revoked_at: now)
  end

  @doc """
  Returns true if session is currently valid (not expired and not revoked).
  """
  def valid?(%__MODULE__{revoked_at: revoked_at, expires_at: expires_at}) do
    now = DateTime.utc_now()
    is_nil(revoked_at) && DateTime.compare(expires_at, now) == :gt
  end

  def valid?(_), do: false

  @doc """
  Returns true if session has been revoked.
  """
  def revoked?(%__MODULE__{revoked_at: revoked_at}), do: not is_nil(revoked_at)
  def revoked?(_), do: true

  @doc """
  Returns true if session has expired.
  """
  def expired?(%__MODULE__{expires_at: expires_at}) do
    DateTime.compare(expires_at, DateTime.utc_now()) != :gt
  end

  def expired?(_), do: true

  # Generate a unique JWT ID
  defp generate_jti do
    :crypto.strong_rand_bytes(32) |> Base.url_encode64(padding: false)
  end
end
