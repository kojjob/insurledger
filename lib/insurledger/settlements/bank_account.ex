defmodule InsurLedger.Settlements.BankAccount do
  @moduledoc """
  Schema for merchant bank accounts used for settlement payouts.

  Supports both traditional bank accounts and mobile money accounts.
  Each merchant can have multiple accounts but only one can be primary.
  """

  use Ecto.Schema
  import Ecto.Changeset

  alias InsurLedger.Merchants.Merchant

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @account_types ~w(bank mobile_money)
  @mobile_networks ~w(mtn vodafone airteltigo)

  schema "bank_accounts" do
    belongs_to :merchant, Merchant

    # Bank account details
    field :account_name, :string
    field :account_number, :string
    field :bank_code, :string
    field :bank_name, :string
    field :branch, :string

    # Account type
    field :account_type, :string, default: "bank"

    # For mobile money
    field :mobile_network, :string

    # Status flags
    field :is_primary, :boolean, default: false
    field :is_verified, :boolean, default: false
    field :verified_at, :utc_datetime

    # Metadata
    field :metadata, :map, default: %{}

    timestamps()
  end

  @doc """
  Changeset for creating a new bank account.
  """
  def changeset(bank_account, attrs) do
    bank_account
    |> cast(attrs, [
      :merchant_id,
      :account_name,
      :account_number,
      :bank_code,
      :bank_name,
      :branch,
      :account_type,
      :mobile_network,
      :is_primary,
      :is_verified,
      :verified_at,
      :metadata
    ])
    |> validate_required([:account_name, :account_number, :bank_code])
    |> validate_inclusion(:account_type, @account_types)
    |> validate_mobile_network()
    |> foreign_key_constraint(:merchant_id)
    |> unique_constraint([:merchant_id, :account_number, :bank_code],
      message: "this account already exists"
    )
  end

  @doc """
  Changeset for updating an existing bank account.
  """
  def update_changeset(bank_account, attrs) do
    bank_account
    |> cast(attrs, [
      :account_name,
      :bank_name,
      :branch,
      :is_primary,
      :is_verified,
      :verified_at,
      :metadata
    ])
  end

  @doc """
  Changeset for setting as primary account.
  """
  def primary_changeset(bank_account, is_primary) do
    bank_account
    |> change(is_primary: is_primary)
  end

  # Private functions

  defp validate_mobile_network(changeset) do
    case get_field(changeset, :account_type) do
      "mobile_money" ->
        changeset
        |> validate_required([:mobile_network])
        |> validate_inclusion(:mobile_network, @mobile_networks)

      _ ->
        changeset
    end
  end
end
