defmodule InsurLedger.Accounts do
  @moduledoc """
  The Accounts context handles user management, authentication, and device binding.

  This is a critical security boundary for the mobile money system:
  - Users authenticate via PIN (4-6 digits)
  - Devices must be bound before transactions
  - Sessions track authenticated state per device
  - Failed PIN attempts result in account lockout

  Key security features:
  - PIN hashing with bcrypt
  - Account lockout after 3 failed attempts
  - Device binding for transaction security
  - Session revocation for compromised devices
  """

  import Ecto.Query, warn: false
  alias InsurLedger.Repo
  alias InsurLedger.Accounts.{User, Device, Session}
  alias InsurLedger.Ledger

  # ============================================================================
  # User Registration & Management
  # ============================================================================

  @doc """
  Registers a new user with a wallet account.

  Creates the user with pending_verification status and automatically
  provisions a wallet account in the Ledger context.

  ## Examples

      iex> register_user(%{phone: "+233244123456", pin: "1234", pin_confirmation: "1234"})
      {:ok, %User{}}

      iex> register_user(%{phone: "invalid", pin: "123"})
      {:error, %Ecto.Changeset{}}
  """
  def register_user(attrs) do
    Repo.transaction(fn ->
      user_id = Ecto.UUID.generate()

      # Create wallet account first
      wallet_attrs = %{
        code: "WALLET:user_#{user_id}",
        name: "User Wallet - #{attrs[:phone] || attrs["phone"]}",
        account_type: :liability,
        currency: "GHS"
      }

      wallet_account =
        case Ledger.create_account(wallet_attrs) do
          {:ok, account} -> account
          {:error, changeset} -> Repo.rollback(changeset)
        end

      # Create user with wallet linked
      user_changeset =
        %User{id: user_id}
        |> User.registration_changeset(attrs)
        |> Ecto.Changeset.put_change(:wallet_account_id, wallet_account.id)

      case Repo.insert(user_changeset) do
        {:ok, user} -> user
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
  end

  @doc """
  Gets a user by ID.
  """
  def get_user(id) do
    Repo.get(User, id)
  end

  @doc """
  Gets a user by ID. Raises if not found.
  """
  def get_user!(id) do
    Repo.get!(User, id)
  end

  @doc """
  Gets a user by phone number.
  """
  def get_user_by_phone(phone) do
    case Repo.get_by(User, phone: phone) do
      nil -> {:error, :not_found}
      user -> {:ok, user}
    end
  end

  @doc """
  Verifies a user's phone number.

  Transitions user from pending_verification to active status.
  """
  def verify_phone(%User{} = user) do
    user
    |> User.verification_changeset()
    |> Repo.update()
  end

  @doc """
  Changes a user's status.
  """
  def change_user_status(%User{} = user, status, reason \\ nil) do
    user
    |> User.status_changeset(status, reason)
    |> Repo.update()
  end

  @doc """
  Locks a user account.
  """
  def lock_user(%User{} = user, reason) do
    change_user_status(user, :locked, to_string(reason))
  end

  @doc """
  Suspends a user account.
  """
  def suspend_user(%User{} = user, reason) do
    change_user_status(user, :suspended, reason)
  end

  # ============================================================================
  # PIN Authentication
  # ============================================================================

  @doc """
  Authenticates a user with their PIN.

  On success, resets the attempt counter.
  On failure, increments attempts and may lock the account.

  ## Returns
  - `{:ok, user}` - Authentication successful
  - `{:error, :invalid_pin}` - Wrong PIN
  - `{:error, :account_locked}` - Account is locked
  - `{:error, :account_not_active}` - Account is not in a state that allows auth
  """
  def authenticate_user(phone, pin) do
    case get_user_by_phone(phone) do
      {:error, :not_found} ->
        # Prevent timing attacks
        Bcrypt.no_user_verify()
        {:error, :invalid_pin}

      {:ok, user} ->
        authenticate_by_pin(user, pin)
    end
  end

  @doc """
  Authenticates a user with their PIN.
  """
  def authenticate_by_pin(%User{} = user, pin) do
    cond do
      User.locked?(user) ->
        {:error, :account_locked}

      not User.can_authenticate?(user) ->
        {:error, :account_not_active}

      User.verify_pin(user, pin) ->
        # Reset attempts on successful auth
        {:ok, updated_user} = reset_pin_attempts(user)
        {:ok, updated_user}

      true ->
        # Record failed attempt
        {:ok, _user} = record_failed_attempt(user)
        {:error, :invalid_pin}
    end
  end

  defp record_failed_attempt(%User{} = user) do
    user
    |> User.pin_attempt_changeset()
    |> Repo.update()
  end

  defp reset_pin_attempts(%User{} = user) do
    user
    |> User.reset_attempts_changeset()
    |> Repo.update()
  end

  @doc """
  Changes a user's PIN.

  Requires the old PIN for verification.
  """
  def change_pin(%User{} = user, old_pin, new_pin) do
    if User.verify_pin(user, old_pin) do
      user
      |> User.pin_changeset(new_pin)
      |> Repo.update()
    else
      {:error, :invalid_current_pin}
    end
  end

  @doc """
  Changes a user's PIN using a map of attributes.
  """
  def change_pin(%User{} = user, %{old_pin: old_pin, new_pin: new_pin}) do
    change_pin(user, old_pin, new_pin)
  end

  # ============================================================================
  # Device Management
  # ============================================================================

  @doc """
  Binds a device to a user.

  The first device bound to a user becomes the primary device.
  Subsequent devices are non-primary by default.

  ## Examples

      iex> bind_device(user, %{device_id: "abc123", device_name: "iPhone 15", device_type: :ios})
      {:ok, %Device{}}
  """
  def bind_device(%User{} = user, attrs) do
    # Check if user has any existing devices
    is_first_device = count_user_devices(user) == 0

    %Device{}
    |> Device.bind_changeset(user, attrs, is_first_device)
    |> Repo.insert()
  end

  @doc """
  Gets a device by ID.
  """
  def get_device(id) do
    Repo.get(Device, id)
  end

  @doc """
  Gets a device by ID. Raises if not found.
  """
  def get_device!(id) do
    Repo.get!(Device, id)
  end

  @doc """
  Gets a device by user and device_id.
  """
  def get_device_by_device_id(%User{} = user, device_id) do
    Repo.get_by(Device, user_id: user.id, device_id: device_id)
  end

  @doc """
  Lists all devices for a user.
  """
  def list_user_devices(%User{} = user) do
    Device
    |> where([d], d.user_id == ^user.id)
    |> order_by([d], [desc: d.is_primary, desc: d.bound_at])
    |> Repo.all()
  end

  @doc """
  Gets all devices for a user.
  """
  def get_user_devices(%User{} = user) do
    list_user_devices(user)
  end

  @doc """
  Lists active devices for a user.
  """
  def list_active_devices(%User{} = user) do
    Device
    |> where([d], d.user_id == ^user.id and d.status == :active)
    |> order_by([d], [desc: d.is_primary, desc: d.bound_at])
    |> Repo.all()
  end

  @doc """
  Counts devices for a user.
  """
  def count_user_devices(%User{} = user) do
    Device
    |> where([d], d.user_id == ^user.id)
    |> Repo.aggregate(:count, :id)
  end

  @doc """
  Gets the primary device for a user.
  """
  def get_primary_device(%User{} = user) do
    Device
    |> where([d], d.user_id == ^user.id and d.is_primary == true)
    |> Repo.one()
  end

  @doc """
  Updates the last seen timestamp for a device.
  """
  def update_device_last_seen(%Device{} = device) do
    device
    |> Ecto.Changeset.change(last_seen_at: DateTime.utc_now() |> DateTime.truncate(:second))
    |> Repo.update()
  end

  @doc """
  Sets a device as the primary device for a user.

  Unsets any existing primary device first.
  """
  def set_primary_device(%Device{} = device) do
    Repo.transaction(fn ->
      # Unset current primary device(s)
      Device
      |> where([d], d.user_id == ^device.user_id and d.is_primary == true)
      |> Repo.update_all(set: [is_primary: false])

      # Set new primary
      case device |> Device.primary_changeset(true) |> Repo.update() do
        {:ok, updated_device} -> updated_device
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
  end

  @doc """
  Revokes a device, invalidating all its sessions.
  """
  def revoke_device(%Device{} = device) do
    Repo.transaction(fn ->
      # Revoke all sessions for this device
      revoke_device_sessions(device)

      # Revoke the device
      case device |> Device.revoke_changeset() |> Repo.update() do
        {:ok, revoked_device} -> revoked_device
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
  end

  @doc """
  Updates the last_seen_at timestamp for a device.
  """
  def touch_device(%Device{} = device) do
    device
    |> Device.last_seen_changeset()
    |> Repo.update()
  end

  @doc """
  Updates the push token for a device.
  """
  def update_push_token(%Device{} = device, push_token) do
    device
    |> Device.push_token_changeset(push_token)
    |> Repo.update()
  end

  # ============================================================================
  # Session Management
  # ============================================================================

  @doc """
  Creates a new session for a user on a device.

  Only active devices can create sessions.
  """
  def create_session(%User{} = user, %Device{} = device, attrs \\ %{}) do
    if Device.active?(device) do
      %Session{}
      |> Session.create_changeset(user, device, attrs)
      |> Repo.insert()
    else
      {:error, :device_not_active}
    end
  end

  @doc """
  Gets a session by ID.
  """
  def get_session(id) do
    Repo.get(Session, id)
  end

  @doc """
  Gets a session by its JWT ID (jti).

  Returns `{:ok, session}` if valid.
  Returns `{:error, :session_revoked}` if revoked.
  Returns `{:error, :session_expired}` if expired.
  Returns `{:error, :not_found}` if not found.
  """
  def get_session_by_jti(jti) do
    case Repo.get_by(Session, token_jti: jti) do
      nil ->
        {:error, :not_found}

      session ->
        cond do
          Session.revoked?(session) -> {:error, :session_revoked}
          Session.expired?(session) -> {:error, :session_expired}
          true -> {:ok, session}
        end
    end
  end

  @doc """
  Gets a valid session by its JWT ID.

  Returns nil if session is expired or revoked.
  """
  def get_valid_session_by_jti(jti) do
    case get_session_by_jti(jti) do
      {:ok, session} -> session
      _ -> nil
    end
  end

  @doc """
  Revokes a session.
  """
  def revoke_session(%Session{} = session) do
    session
    |> Session.revoke_changeset()
    |> Repo.update()
  end

  @doc """
  Revokes all sessions for a user.
  """
  def revoke_all_user_sessions(%User{} = user) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    {count, _} =
      Session
      |> where([s], s.user_id == ^user.id and is_nil(s.revoked_at))
      |> Repo.update_all(set: [revoked_at: now])

    {:ok, count}
  end

  @doc """
  Revokes all sessions for a device.
  """
  def revoke_device_sessions(%Device{} = device) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    {count, _} =
      Session
      |> where([s], s.device_id == ^device.id and is_nil(s.revoked_at))
      |> Repo.update_all(set: [revoked_at: now])

    {:ok, count}
  end

  @doc """
  Lists all sessions for a user.
  """
  def list_user_sessions(%User{} = user) do
    Session
    |> where([s], s.user_id == ^user.id)
    |> order_by([s], desc: s.inserted_at)
    |> Repo.all()
  end

  @doc """
  Lists active (valid) sessions for a user.
  """
  def list_active_sessions(%User{} = user) do
    now = DateTime.utc_now()

    Session
    |> where([s], s.user_id == ^user.id)
    |> where([s], is_nil(s.revoked_at))
    |> where([s], s.expires_at > ^now)
    |> order_by([s], desc: s.inserted_at)
    |> Repo.all()
  end

  @doc """
  Cleans up expired sessions older than the specified number of days.

  This is intended to be run periodically via Oban job.
  """
  def cleanup_expired_sessions(days_old \\ 90) do
    cutoff = DateTime.utc_now() |> DateTime.add(-days_old * 24 * 60 * 60, :second)

    {count, _} =
      Session
      |> where([s], s.expires_at < ^cutoff)
      |> Repo.delete_all()

    {:ok, count}
  end

  # ============================================================================
  # Full Authentication Flow
  # ============================================================================

  @doc """
  Performs full authentication: verifies credentials and creates session.

  This is the main entry point for mobile app login.

  ## Returns
  - `{:ok, %{user: user, device: device, session: session}}` - Success
  - `{:error, reason}` - Various error conditions
  """
  def authenticate_and_create_session(phone, pin, device_attrs) do
    Repo.transaction(fn ->
      # Step 1: Authenticate user
      user =
        case authenticate_user(phone, pin) do
          {:ok, user} -> user
          {:error, reason} -> Repo.rollback(reason)
        end

      # Step 2: Get or bind device
      device =
        case get_or_bind_device(user, device_attrs) do
          {:ok, device} -> device
          {:error, changeset} -> Repo.rollback(changeset)
        end

      # Step 3: Verify device is active
      unless Device.active?(device) do
        Repo.rollback(:device_revoked)
      end

      # Step 4: Create session
      session =
        case create_session(user, device) do
          {:ok, session} -> session
          {:error, reason} -> Repo.rollback(reason)
        end

      # Step 5: Update device last seen
      {:ok, device} = touch_device(device)

      %{user: user, device: device, session: session}
    end)
  end

  defp get_or_bind_device(%User{} = user, device_attrs) do
    device_id = device_attrs[:device_id] || device_attrs["device_id"]

    case get_device_by_device_id(user, device_id) do
      nil -> bind_device(user, device_attrs)
      device -> {:ok, device}
    end
  end

  # ===========================================
  # PIN Verification
  # ===========================================

  @doc """
  Verifies a user's PIN without updating attempt counters.

  Use this for low-risk operations like confirming payments.
  For full authentication with account locking, use `authenticate_by_pin/2`.

  Returns true if PIN is correct, false otherwise.
  """
  def verify_pin(%User{} = user, pin) when is_binary(pin) do
    User.verify_pin(user, pin)
  end

  def verify_pin(nil, _pin), do: false
  def verify_pin(_user, nil), do: false
end
