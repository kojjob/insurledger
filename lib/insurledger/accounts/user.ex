defmodule InsurLedger.Accounts.User do
  @moduledoc """
  Represents a user in the InsurLedger payment platform.

  Users are identified by their Ghana phone number (+233...).
  Authentication is via 4-6 digit PIN.

  User lifecycle:
  - pending_verification: Phone not yet verified via OTP
  - active: Normal operational status
  - suspended: Temporarily disabled (fraud investigation, etc.)
  - locked: PIN lockout after 3 failed attempts
  - closed: Account permanently closed
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @user_statuses [:pending_verification, :active, :suspended, :locked, :closed]
  @ghana_phone_regex ~r/^\+233[0-9]{9}$/
  @max_pin_attempts 3

  schema "users" do
    field :phone, :string
    field :phone_verified_at, :utc_datetime

    field :pin_hash, :string
    field :pin_attempts, :integer, default: 0
    field :pin_locked_until, :utc_datetime

    # Virtual fields for PIN handling
    field :pin, :string, virtual: true
    field :pin_confirmation, :string, virtual: true

    field :first_name, :string
    field :last_name, :string

    field :status, Ecto.Enum, values: @user_statuses, default: :pending_verification
    field :status_reason, :string

    field :wallet_account_id, :binary_id

    has_many :devices, InsurLedger.Accounts.Device
    has_many :sessions, InsurLedger.Accounts.Session

    timestamps(type: :utc_datetime)
  end

  @doc """
  Changeset for user registration.
  Validates Ghana phone format and PIN requirements.
  """
  def registration_changeset(user, attrs) do
    user
    |> cast(attrs, [:phone, :pin, :pin_confirmation, :first_name, :last_name])
    |> validate_required([:pin, :pin_confirmation])
    |> validate_phone()
    |> validate_pin()
    |> validate_pin_confirmation()
    |> hash_pin()
    |> unique_constraint(:phone)
  end

  @doc """
  Changeset for phone verification.
  """
  def verification_changeset(user) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    user
    |> change(phone_verified_at: now, status: :active)
  end

  @doc """
  Changeset for status changes.
  """
  def status_changeset(user, status, reason \\ nil) do
    user
    |> change(status: status, status_reason: reason)
  end

  @doc """
  Changeset for PIN change.
  """
  def pin_changeset(user, new_pin) do
    user
    |> cast(%{pin: new_pin}, [:pin])
    |> validate_pin()
    |> hash_pin()
  end

  @doc """
  Changeset for recording failed PIN attempts.
  """
  def pin_attempt_changeset(user) do
    new_attempts = user.pin_attempts + 1
    changes = %{pin_attempts: new_attempts}

    changes =
      if new_attempts >= @max_pin_attempts do
        Map.put(changes, :status, :locked)
      else
        changes
      end

    change(user, changes)
  end

  @doc """
  Changeset for resetting PIN attempts (on successful auth).
  """
  def reset_attempts_changeset(user) do
    change(user, pin_attempts: 0)
  end

  @doc """
  Changeset for linking wallet account.
  """
  def wallet_changeset(user, wallet_account_id) do
    change(user, wallet_account_id: wallet_account_id)
  end

  @doc """
  Verifies a PIN against the stored hash.
  """
  def verify_pin(%__MODULE__{pin_hash: hash}, pin) when is_binary(pin) do
    Bcrypt.verify_pass(pin, hash)
  end

  def verify_pin(_, _), do: false

  @doc """
  Returns true if user is in a locked state.
  """
  def locked?(%__MODULE__{status: :locked}), do: true
  def locked?(%__MODULE__{status: :suspended}), do: true
  def locked?(%__MODULE__{status: :closed}), do: true
  def locked?(_), do: false

  @doc """
  Returns true if user can authenticate.
  """
  def can_authenticate?(%__MODULE__{status: :active}), do: true
  def can_authenticate?(%__MODULE__{status: :pending_verification}), do: true
  def can_authenticate?(_), do: false

  # Private validation helpers

  defp validate_phone(changeset) do
    phone = get_field(changeset, :phone)

    if is_nil(phone) || phone == "" do
      add_error(changeset, :phone, "is not a valid Ghana phone number")
    else
      validate_format(changeset, :phone, @ghana_phone_regex,
        message: "is not a valid Ghana phone number"
      )
    end
  end

  defp validate_pin(changeset) do
    changeset
    |> validate_length(:pin, min: 4, max: 6, message: "should be 4 to 6 characters")
    |> validate_format(:pin, ~r/^[0-9]+$/, message: "must contain only digits")
  end

  defp validate_pin_confirmation(changeset) do
    pin = get_change(changeset, :pin)
    pin_confirmation = get_change(changeset, :pin_confirmation)

    if pin && pin_confirmation && pin != pin_confirmation do
      add_error(changeset, :pin_confirmation, "does not match confirmation")
    else
      changeset
    end
  end

  defp hash_pin(changeset) do
    case get_change(changeset, :pin) do
      nil ->
        changeset

      pin ->
        changeset
        |> put_change(:pin_hash, Bcrypt.hash_pwd_salt(pin))
        |> delete_change(:pin)
        |> delete_change(:pin_confirmation)
    end
  end
end
