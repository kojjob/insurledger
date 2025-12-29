defmodule InsurLedger.Insurance.Broker do
  @moduledoc """
  Represents an insurance broker in the InsurLedger platform.

  A broker is a business entity that manages insurance agents. Each broker:
  - Has a unique broker_code for identification
  - Has an owner (user) who manages the brokerage
  - Has a commission account (ledger) for receiving commission payouts
  - Can have multiple agents operating under them
  - Has a Paystack subaccount for receiving split payments

  Broker lifecycle:
  - pending_verification: Newly registered, awaiting KYC/compliance verification
  - active: Verified and operational
  - suspended: Temporarily disabled (compliance, fraud, etc.)
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @broker_statuses [:pending_verification, :active, :suspended]
  @supported_currencies ["GHS", "NGN"]
  @ghana_phone_regex ~r/^\+233[0-9]{9}$/
  @nigeria_phone_regex ~r/^\+234[0-9]{10}$/

  schema "brokers" do
    field :broker_code, :string
    field :business_name, :string
    field :trading_name, :string

    field :status, Ecto.Enum, values: @broker_statuses, default: :pending_verification
    field :status_reason, :string

    # Contact information
    field :contact_phone, :string
    field :contact_email, :string
    field :address, :string

    # Business registration
    field :registration_number, :string
    field :tax_id, :string
    field :license_number, :string

    # Commission configuration
    field :broker_commission_rate, :decimal, default: Decimal.new("10.00")
    field :preferred_currency, :string, default: "GHS"

    # Paystack integration for split payments
    field :paystack_subaccount_code, :string
    field :bank_code, :string
    field :bank_account_number, :string
    field :bank_account_name, :string

    # Verification tracking
    field :verified_at, :utc_datetime

    # Metadata for flexible data storage
    field :metadata, :map, default: %{}

    # Relationships
    belongs_to :owner, InsurLedger.Accounts.User
    belongs_to :commission_account, InsurLedger.Ledger.Account

    has_many :agents, InsurLedger.Insurance.Agent
    has_many :agent_invitations, InsurLedger.Insurance.AgentInvitation
    has_many :policies, InsurLedger.Insurance.Policy

    timestamps(type: :utc_datetime)
  end

  @doc """
  Changeset for creating a new broker.
  """
  def create_changeset(broker, attrs) do
    broker
    |> cast(attrs, [
      :business_name,
      :trading_name,
      :owner_id,
      :contact_phone,
      :contact_email,
      :address,
      :registration_number,
      :tax_id,
      :license_number,
      :broker_commission_rate,
      :preferred_currency,
      :bank_code,
      :bank_account_number,
      :bank_account_name,
      :metadata
    ])
    |> validate_required([:business_name, :owner_id, :contact_phone, :contact_email])
    |> validate_phone(:contact_phone)
    |> validate_email()
    |> validate_inclusion(:preferred_currency, @supported_currencies)
    |> validate_commission_rate()
    |> generate_broker_code()
    |> foreign_key_constraint(:owner_id)
    |> unique_constraint(:broker_code)
    |> unique_constraint(:owner_id, message: "already owns a brokerage")
  end

  @doc """
  Changeset for linking the commission account.
  """
  def commission_account_changeset(broker, commission_account_id) do
    change(broker, commission_account_id: commission_account_id)
  end

  @doc """
  Changeset for linking the Paystack subaccount.
  """
  def paystack_subaccount_changeset(broker, subaccount_code) do
    change(broker, paystack_subaccount_code: subaccount_code)
  end

  @doc """
  Changeset for verifying a broker.
  """
  def verify_changeset(broker) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    broker
    |> change(status: :active, verified_at: now, status_reason: nil)
  end

  @doc """
  Changeset for activating a broker (alias for verify_changeset for test fixtures).
  """
  def activate_changeset(broker) do
    verify_changeset(broker)
  end

  @doc """
  Changeset for suspending a broker.
  """
  def suspend_changeset(broker, reason) do
    broker
    |> change(status: :suspended, status_reason: reason)
  end

  @doc """
  Changeset for reactivating a suspended broker.
  """
  def reactivate_changeset(broker) do
    broker
    |> change(status: :active, status_reason: nil)
  end

  @doc """
  Changeset for updating broker settings.
  """
  def settings_changeset(broker, attrs) do
    broker
    |> cast(attrs, [
      :business_name,
      :trading_name,
      :contact_phone,
      :contact_email,
      :address,
      :broker_commission_rate,
      :preferred_currency,
      :bank_code,
      :bank_account_number,
      :bank_account_name,
      :metadata
    ])
    |> validate_required([:business_name, :contact_phone, :contact_email])
    |> validate_phone(:contact_phone)
    |> validate_email()
    |> validate_inclusion(:preferred_currency, @supported_currencies)
    |> validate_commission_rate()
  end

  @doc """
  Changeset for updating bank details (for payouts).
  """
  def bank_details_changeset(broker, attrs) do
    broker
    |> cast(attrs, [:bank_code, :bank_account_number, :bank_account_name])
    |> validate_required([:bank_code, :bank_account_number, :bank_account_name])
    |> validate_length(:bank_account_number, min: 10, max: 15)
  end

  @doc """
  Returns true if broker can accept policies.
  """
  def can_accept_policies?(%__MODULE__{status: :active}), do: true
  def can_accept_policies?(_), do: false

  @doc """
  Returns true if broker is verified.
  """
  def verified?(%__MODULE__{verified_at: nil}), do: false
  def verified?(%__MODULE__{verified_at: _}), do: true

  # Private helpers

  defp validate_phone(changeset, field) do
    phone = get_change(changeset, field)
    currency = get_field(changeset, :preferred_currency) || "GHS"

    if is_nil(phone) do
      changeset
    else
      regex = if currency == "NGN", do: @nigeria_phone_regex, else: @ghana_phone_regex
      country = if currency == "NGN", do: "Nigeria", else: "Ghana"

      if Regex.match?(regex, phone) do
        changeset
      else
        add_error(changeset, field, "is not a valid #{country} phone number")
      end
    end
  end

  defp validate_email(changeset) do
    email = get_change(changeset, :contact_email)

    if is_nil(email) do
      changeset
    else
      validate_format(changeset, :contact_email, ~r/@/, message: "must be a valid email")
    end
  end

  defp validate_commission_rate(changeset) do
    rate = get_change(changeset, :broker_commission_rate)

    if is_nil(rate) do
      changeset
    else
      changeset
      |> validate_number(:broker_commission_rate, greater_than_or_equal_to: 0, less_than_or_equal_to: 50)
    end
  end

  defp generate_broker_code(changeset) do
    if get_change(changeset, :broker_code) do
      changeset
    else
      code = "BRK#{:crypto.strong_rand_bytes(6) |> Base.encode16()}"
      put_change(changeset, :broker_code, code)
    end
  end
end
