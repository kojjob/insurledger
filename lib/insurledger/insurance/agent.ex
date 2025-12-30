defmodule InsurLedger.Insurance.Agent do
  @moduledoc """
  Represents an insurance agent in the InsurLedger platform.

  An agent is a person who sells insurance policies on behalf of a broker. Each agent:
  - Has a unique agent_code for identification
  - Belongs to exactly one broker
  - Has a user account for authentication
  - Has a commission account (ledger) for receiving commission payouts
  - Has a Paystack subaccount for receiving split payments
  - Must complete KYC verification before becoming active

  Agent lifecycle:
  - pending_kyc: Newly created, awaiting KYC submission
  - kyc_submitted: KYC documents submitted to Smile Identity
  - kyc_failed: KYC verification failed (can resubmit)
  - active: Verified and operational
  - suspended: Temporarily disabled (compliance, fraud, etc.)
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @agent_statuses [:pending_kyc, :kyc_submitted, :kyc_failed, :active, :suspended]
  @kyc_statuses [:not_started, :pending, :verified, :failed, :manual_review]
  @id_types ["national_id", "passport", "drivers_license", "voter_id"]
  @ghana_phone_regex ~r/^\+233[0-9]{9}$/
  @nigeria_phone_regex ~r/^\+234[0-9]{10}$/

  schema "agents" do
    field :agent_code, :string

    # Personal information
    field :first_name, :string
    field :last_name, :string
    field :phone, :string
    field :email, :string

    # Status tracking
    field :status, Ecto.Enum, values: @agent_statuses, default: :pending_kyc
    field :status_reason, :string

    # Commission configuration (percentage of premium)
    field :commission_rate, :decimal, default: Decimal.new("15.00")

    # Paystack integration for direct payouts
    field :paystack_subaccount_code, :string

    # KYC verification (Smile Identity)
    field :kyc_status, Ecto.Enum, values: @kyc_statuses, default: :not_started
    field :kyc_reference, :string
    field :kyc_submitted_at, :utc_datetime
    field :kyc_verified_at, :utc_datetime
    field :kyc_data, :map, default: %{}

    # ID document information
    field :id_type, :string
    field :id_number, :string

    # Activation timestamps
    field :activated_at, :utc_datetime
    field :suspended_at, :utc_datetime

    # Relationships
    belongs_to :user, InsurLedger.Accounts.User
    belongs_to :broker, InsurLedger.Insurance.Broker
    belongs_to :commission_account, InsurLedger.Ledger.Account

    has_many :policies, InsurLedger.Insurance.Policy

    # Note: Commissions use polymorphic recipient_id/recipient_type pattern
    # Use Commissions.list_for_recipient/2 to query agent commissions

    timestamps(type: :utc_datetime)
  end

  @doc """
  Changeset for creating a new agent from an invitation (requires broker_id).
  """
  def create_changeset(agent, attrs) do
    agent
    |> cast(attrs, [
      :user_id,
      :broker_id,
      :first_name,
      :last_name,
      :phone,
      :email,
      :commission_rate
    ])
    |> validate_required([:user_id, :broker_id, :first_name, :last_name, :phone])
    |> validate_phone(:phone)
    |> validate_email()
    |> validate_commission_rate()
    |> generate_agent_code()
    |> foreign_key_constraint(:user_id)
    |> foreign_key_constraint(:broker_id)
    |> unique_constraint(:agent_code)
    |> unique_constraint(:user_id, message: "already has an agent profile")
    |> unique_constraint(:email)
  end

  @doc """
  Changeset for creating an independent agent (self-registration without broker).

  Independent agents can register directly and be assigned to a broker later.
  They start in pending_kyc status and have a default commission rate.
  """
  def independent_registration_changeset(agent, attrs) do
    agent
    |> cast(attrs, [
      :user_id,
      :first_name,
      :last_name,
      :phone,
      :email,
      :commission_rate
    ])
    |> validate_required([:user_id, :first_name, :last_name, :phone])
    |> validate_phone(:phone)
    |> validate_email()
    |> validate_commission_rate()
    |> generate_agent_code()
    |> foreign_key_constraint(:user_id)
    |> unique_constraint(:agent_code)
    |> unique_constraint(:user_id, message: "already has an agent profile")
    |> unique_constraint(:email)
  end

  @doc """
  Changeset for linking the commission account.
  """
  def commission_account_changeset(agent, commission_account_id) do
    change(agent, commission_account_id: commission_account_id)
  end

  @doc """
  Changeset for linking the Paystack subaccount.
  """
  def paystack_subaccount_changeset(agent, subaccount_code) do
    change(agent, paystack_subaccount_code: subaccount_code)
  end

  @doc """
  Changeset for submitting KYC documents.
  """
  def submit_kyc_changeset(agent, attrs) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    agent
    |> cast(attrs, [:id_type, :id_number, :kyc_reference, :kyc_data])
    |> validate_required([:id_type, :id_number, :kyc_reference])
    |> validate_inclusion(:id_type, @id_types)
    |> put_change(:kyc_status, :pending)
    |> put_change(:kyc_submitted_at, now)
    |> put_change(:status, :kyc_submitted)
    |> unique_constraint(:kyc_reference)
  end

  @doc """
  Changeset for processing KYC verification result.
  """
  def kyc_result_changeset(agent, result, kyc_data \\ %{}) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    case result do
      :verified ->
        agent
        |> change(
          kyc_status: :verified,
          kyc_verified_at: now,
          kyc_data: Map.merge(agent.kyc_data || %{}, kyc_data),
          status: :active,
          activated_at: now
        )

      :failed ->
        agent
        |> change(
          kyc_status: :failed,
          kyc_data: Map.merge(agent.kyc_data || %{}, kyc_data),
          status: :kyc_failed,
          status_reason: kyc_data["failure_reason"] || "KYC verification failed"
        )

      :manual_review ->
        agent
        |> change(
          kyc_status: :manual_review,
          kyc_data: Map.merge(agent.kyc_data || %{}, kyc_data)
        )
    end
  end

  @doc """
  Changeset for activating an agent manually (admin override).
  """
  def activate_changeset(agent) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    agent
    |> change(
      status: :active,
      activated_at: now,
      status_reason: nil,
      suspended_at: nil
    )
  end

  @doc """
  Changeset for suspending an agent.
  """
  def suspend_changeset(agent, reason) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    agent
    |> change(
      status: :suspended,
      status_reason: reason,
      suspended_at: now
    )
  end

  @doc """
  Changeset for reactivating a suspended agent.
  """
  def reactivate_changeset(agent) do
    agent
    |> change(
      status: :active,
      status_reason: nil,
      suspended_at: nil
    )
  end

  @doc """
  Changeset for updating agent profile.
  """
  def profile_changeset(agent, attrs) do
    agent
    |> cast(attrs, [:first_name, :last_name, :phone, :email])
    |> validate_required([:first_name, :last_name, :phone])
    |> validate_phone(:phone)
    |> validate_email()
    |> unique_constraint(:email)
  end

  @doc """
  Changeset for updating commission rate (broker only).
  """
  def commission_rate_changeset(agent, rate) do
    agent
    |> change(commission_rate: rate)
    |> validate_commission_rate()
  end

  @doc """
  Returns true if agent can sell policies.
  """
  def can_sell_policies?(%__MODULE__{status: :active}), do: true
  def can_sell_policies?(_), do: false

  @doc """
  Returns true if agent has completed KYC verification.
  """
  def kyc_verified?(%__MODULE__{kyc_status: :verified}), do: true
  def kyc_verified?(_), do: false

  @doc """
  Returns the agent's full name.
  """
  def full_name(%__MODULE__{first_name: first, last_name: last}) do
    "#{first} #{last}"
  end

  # Private helpers

  defp validate_phone(changeset, field) do
    phone = get_change(changeset, field)

    if is_nil(phone) do
      changeset
    else
      # Check both Ghana and Nigeria phone formats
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

  defp generate_agent_code(changeset) do
    if get_change(changeset, :agent_code) do
      changeset
    else
      code = "AGT#{:crypto.strong_rand_bytes(6) |> Base.encode16()}"
      put_change(changeset, :agent_code, code)
    end
  end
end
