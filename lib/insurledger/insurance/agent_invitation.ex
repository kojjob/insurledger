defmodule InsurLedger.Insurance.AgentInvitation do
  @moduledoc """
  Represents an invitation for a person to become an agent under a broker.

  Brokers invite potential agents via phone number. The invitation includes:
  - Contact information (phone, email, name)
  - Preset commission rate for the new agent
  - Unique token for secure acceptance
  - Expiration time (default 7 days)

  Invitation lifecycle:
  - pending: Invitation sent, awaiting acceptance
  - accepted: Invitation accepted, agent created
  - expired: Invitation passed its expiration time
  - revoked: Broker manually cancelled the invitation

  The invitation token is used to securely accept the invitation,
  which creates a new agent linked to the specified broker.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @invitation_statuses [:pending, :accepted, :expired, :revoked]
  @default_expiration_days 7
  @max_resend_count 5

  @ghana_phone_regex ~r/^\+233[0-9]{9}$/
  @nigeria_phone_regex ~r/^\+234[0-9]{10}$/

  schema "agent_invitations" do
    # Invitee contact information
    field :phone, :string
    field :email, :string
    field :first_name, :string
    field :last_name, :string

    # Commission rate preset by broker
    field :commission_rate, :decimal, default: Decimal.new("15.00")

    # Unique token for acceptance
    field :token, :string

    # Status tracking
    field :status, Ecto.Enum, values: @invitation_statuses, default: :pending
    field :status_reason, :string

    # Expiration
    field :expires_at, :utc_datetime

    # Lifecycle timestamps
    field :sent_at, :utc_datetime
    field :accepted_at, :utc_datetime
    field :revoked_at, :utc_datetime

    # Optional custom message from broker
    field :message, :string

    # Resend tracking
    field :resend_count, :integer, default: 0
    field :last_resent_at, :utc_datetime

    # Metadata for additional tracking
    field :metadata, :map, default: %{}

    # Relationships
    belongs_to :broker, InsurLedger.Insurance.Broker
    belongs_to :agent, InsurLedger.Insurance.Agent

    timestamps(type: :utc_datetime)
  end

  @doc """
  Changeset for creating a new invitation.
  """
  def create_changeset(invitation, attrs) do
    invitation
    |> cast(attrs, [
      :broker_id,
      :phone,
      :email,
      :first_name,
      :last_name,
      :commission_rate,
      :message,
      :metadata
    ])
    |> validate_required([
      :broker_id,
      :phone,
      :first_name,
      :last_name,
      :commission_rate
    ])
    |> validate_phone(:phone)
    |> validate_email()
    |> validate_commission_rate()
    |> generate_token()
    |> set_expiration()
    |> foreign_key_constraint(:broker_id)
    |> unique_constraint(:token)
    |> unique_constraint([:broker_id, :phone],
      name: :unique_pending_invitation_per_phone,
      message: "already has a pending invitation"
    )
  end

  @doc """
  Changeset for marking invitation as sent.
  """
  def send_changeset(invitation) do
    if invitation.status != :pending do
      invitation
      |> change()
      |> add_error(:status, "can only send a pending invitation")
    else
      now = DateTime.utc_now() |> DateTime.truncate(:second)
      change(invitation, sent_at: now)
    end
  end

  @doc """
  Changeset for accepting an invitation.

  Links to the newly created agent.
  """
  def accept_changeset(invitation, agent_id) do
    cond do
      invitation.status != :pending ->
        invitation
        |> change()
        |> add_error(:status, "can only accept a pending invitation")

      expired?(invitation) ->
        invitation
        |> change()
        |> add_error(:expires_at, "invitation has expired")

      true ->
        now = DateTime.utc_now() |> DateTime.truncate(:second)

        invitation
        |> change(
          status: :accepted,
          agent_id: agent_id,
          accepted_at: now
        )
        |> foreign_key_constraint(:agent_id)
    end
  end

  @doc """
  Changeset for expiring an invitation.
  """
  def expire_changeset(invitation) do
    if invitation.status != :pending do
      invitation
      |> change()
      |> add_error(:status, "can only expire a pending invitation")
    else
      change(invitation, status: :expired, status_reason: "Invitation expired")
    end
  end

  @doc """
  Changeset for revoking an invitation.
  """
  def revoke_changeset(invitation, reason \\ nil) do
    if invitation.status != :pending do
      invitation
      |> change()
      |> add_error(:status, "can only revoke a pending invitation")
    else
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      invitation
      |> change(
        status: :revoked,
        status_reason: reason || "Revoked by broker",
        revoked_at: now
      )
    end
  end

  @doc """
  Changeset for resending an invitation.

  Generates a new token and resets expiration.
  """
  def resend_changeset(invitation) do
    cond do
      invitation.status != :pending ->
        invitation
        |> change()
        |> add_error(:status, "can only resend a pending invitation")

      invitation.resend_count >= @max_resend_count ->
        invitation
        |> change()
        |> add_error(:resend_count, "maximum resend limit reached")

      true ->
        now = DateTime.utc_now() |> DateTime.truncate(:second)

        invitation
        |> change(
          resend_count: invitation.resend_count + 1,
          last_resent_at: now,
          sent_at: now
        )
        |> generate_token()
        |> set_expiration()
    end
  end

  @doc """
  Returns true if the invitation has expired.
  """
  def expired?(%__MODULE__{status: :expired}), do: true
  def expired?(%__MODULE__{expires_at: nil}), do: false
  def expired?(%__MODULE__{status: :pending, expires_at: expires_at}) do
    DateTime.compare(DateTime.utc_now(), expires_at) == :gt
  end
  def expired?(_), do: false

  @doc """
  Returns true if the invitation is still valid and can be accepted.
  """
  def valid?(%__MODULE__{status: :pending} = invitation) do
    not expired?(invitation)
  end
  def valid?(_), do: false

  @doc """
  Returns true if the invitation is in a terminal state.
  """
  def terminal?(%__MODULE__{status: status}) when status in [:accepted, :expired, :revoked], do: true
  def terminal?(_), do: false

  @doc """
  Returns true if the invitation is pending.
  """
  def pending?(%__MODULE__{status: :pending}), do: true
  def pending?(_), do: false

  @doc """
  Returns true if the invitation was accepted.
  """
  def accepted?(%__MODULE__{status: :accepted}), do: true
  def accepted?(_), do: false

  @doc """
  Returns true if the invitation can be resent.
  """
  def can_resend?(%__MODULE__{status: :pending, resend_count: count}) do
    count < @max_resend_count
  end
  def can_resend?(_), do: false

  @doc """
  Returns the invitee's full name.
  """
  def full_name(%__MODULE__{first_name: first, last_name: last}) do
    "#{first} #{last}"
  end

  @doc """
  Returns the time remaining until expiration.
  """
  def time_until_expiration(%__MODULE__{expires_at: nil}), do: nil
  def time_until_expiration(%__MODULE__{expires_at: expires_at}) do
    case DateTime.compare(expires_at, DateTime.utc_now()) do
      :gt -> DateTime.diff(expires_at, DateTime.utc_now(), :second)
      _ -> 0
    end
  end

  @doc """
  Returns the list of valid invitation statuses.
  """
  def valid_statuses, do: @invitation_statuses

  @doc """
  Returns the default expiration period in days.
  """
  def default_expiration_days, do: @default_expiration_days

  @doc """
  Returns the maximum resend count.
  """
  def max_resend_count, do: @max_resend_count

  # Private helpers

  defp validate_phone(changeset, field) do
    phone = get_change(changeset, field)

    if is_nil(phone) do
      changeset
    else
      if Regex.match?(@ghana_phone_regex, phone) or Regex.match?(@nigeria_phone_regex, phone) do
        changeset
      else
        add_error(changeset, field, "is not a valid Ghana or Nigeria phone number")
      end
    end
  end

  defp validate_email(changeset) do
    email = get_change(changeset, :email)

    if is_nil(email) do
      changeset
    else
      validate_format(changeset, :email, ~r/@/, message: "must be a valid email")
    end
  end

  defp validate_commission_rate(changeset) do
    rate = get_change(changeset, :commission_rate)

    if is_nil(rate) do
      changeset
    else
      changeset
      |> validate_number(:commission_rate,
        greater_than_or_equal_to: 0,
        less_than_or_equal_to: 50,
        message: "must be between 0 and 50 percent"
      )
    end
  end

  defp generate_token(changeset) do
    # Always generate a new token (even on resend)
    token = :crypto.strong_rand_bytes(32) |> Base.url_encode64(padding: false)
    put_change(changeset, :token, token)
  end

  defp set_expiration(changeset) do
    expires_at =
      DateTime.utc_now()
      |> DateTime.add(@default_expiration_days * 24 * 60 * 60, :second)
      |> DateTime.truncate(:second)

    put_change(changeset, :expires_at, expires_at)
  end
end
