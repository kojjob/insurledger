defmodule InsurLedger.Merchants.Merchant do
  @moduledoc """
  Represents a merchant in the InsurLedger payment platform.

  A merchant is a business entity that accepts payments. Each merchant:
  - Has a unique merchant_code for identification
  - Can have multiple locations (physical stores)
  - Has an owner (user) who manages the account
  - Has a settlement account for receiving funds

  Merchant lifecycle:
  - pending_verification: Newly registered, awaiting KYC
  - active: Verified and operational
  - suspended: Temporarily disabled (compliance, fraud, etc.)
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @merchant_statuses [:pending_verification, :active, :suspended]
  @business_types [:retail, :food_beverage, :services, :healthcare, :education, :transport, :other]
  @ghana_phone_regex ~r/^\+233[0-9]{9}$/

  schema "merchants" do
    field :merchant_code, :string
    field :business_name, :string
    field :business_type, Ecto.Enum, values: @business_types

    field :status, Ecto.Enum, values: @merchant_statuses, default: :pending_verification
    field :status_reason, :string

    field :owner_phone, :string
    field :owner_email, :string
    field :settlement_phone, :string
    field :tax_id, :string

    # Settings fields
    field :webhook_url, :string
    field :callback_url, :string
    field :daily_limit, :integer, default: 5_000_000  # in pesewas (GH₵50,000)
    field :per_transaction_limit, :integer, default: 500_000  # in pesewas (GH₵5,000)
    field :notifications_enabled, :boolean, default: true
    field :email_notifications, :boolean, default: true
    field :sms_notifications, :boolean, default: false

    field :verified_at, :utc_datetime

    belongs_to :owner, InsurLedger.Accounts.User
    belongs_to :settlement_account, InsurLedger.Ledger.Account

    has_many :locations, InsurLedger.Merchants.Location

    timestamps(type: :utc_datetime)
  end

  @doc """
  Changeset for creating a new merchant.
  """
  def create_changeset(merchant, attrs) do
    merchant
    |> cast(attrs, [
      :business_name,
      :business_type,
      :owner_id,
      :owner_phone,
      :owner_email,
      :settlement_phone,
      :tax_id
    ])
    |> validate_required([:business_name, :business_type, :owner_id, :owner_phone])
    |> validate_inclusion(:business_type, @business_types)
    |> validate_phone(:owner_phone)
    |> validate_phone(:settlement_phone)
    |> validate_email()
    |> generate_merchant_code()
    |> foreign_key_constraint(:owner_id)
    |> unique_constraint(:merchant_code)
  end

  @doc """
  Changeset for linking the settlement account.
  """
  def settlement_account_changeset(merchant, settlement_account_id) do
    change(merchant, settlement_account_id: settlement_account_id)
  end

  @doc """
  Changeset for verifying a merchant.
  """
  def verify_changeset(merchant) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    merchant
    |> change(status: :active, verified_at: now)
  end

  @doc """
  Changeset for suspending a merchant.
  """
  def suspend_changeset(merchant, reason) do
    merchant
    |> change(status: :suspended, status_reason: reason)
  end

  @doc """
  Changeset for reactivating a suspended merchant.
  """
  def reactivate_changeset(merchant) do
    merchant
    |> change(status: :active, status_reason: nil)
  end

  @doc """
  Changeset for updating merchant settings.
  """
  def settings_changeset(merchant, attrs) do
    merchant
    |> cast(attrs, [
      :business_name,
      :owner_email,
      :owner_phone,
      :webhook_url,
      :callback_url,
      :daily_limit,
      :per_transaction_limit,
      :notifications_enabled,
      :email_notifications,
      :sms_notifications
    ])
    |> validate_required([:business_name])
    |> validate_phone(:owner_phone)
    |> validate_email()
    |> validate_url(:webhook_url)
    |> validate_url(:callback_url)
    |> validate_number(:daily_limit, greater_than: 0, less_than_or_equal_to: 100_000_000)
    |> validate_number(:per_transaction_limit, greater_than: 0, less_than_or_equal_to: 10_000_000)
  end

  @doc """
  Returns true if merchant can accept payments.
  """
  def can_accept_payments?(%__MODULE__{status: :active}), do: true
  def can_accept_payments?(_), do: false

  # Private helpers

  defp validate_phone(changeset, field) do
    phone = get_change(changeset, field)

    if is_nil(phone) do
      changeset
    else
      if Regex.match?(@ghana_phone_regex, phone) do
        changeset
      else
        add_error(changeset, field, "is not a valid Ghana phone number")
      end
    end
  end

  defp validate_email(changeset) do
    email = get_change(changeset, :owner_email)

    if is_nil(email) do
      changeset
    else
      validate_format(changeset, :owner_email, ~r/@/, message: "must be a valid email")
    end
  end

  defp validate_url(changeset, field) do
    url = get_change(changeset, field)

    if is_nil(url) or url == "" do
      changeset
    else
      case URI.parse(url) do
        %URI{scheme: scheme, host: host} when scheme in ["http", "https"] and not is_nil(host) ->
          changeset

        _ ->
          add_error(changeset, field, "must be a valid URL starting with http:// or https://")
      end
    end
  end

  defp generate_merchant_code(changeset) do
    if get_change(changeset, :merchant_code) do
      changeset
    else
      code = "MCH#{:crypto.strong_rand_bytes(6) |> Base.encode16()}"
      put_change(changeset, :merchant_code, code)
    end
  end
end
