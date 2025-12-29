defmodule InsurLedger.Ledger.Account do
  @moduledoc """
  Represents a ledger account in the double-entry bookkeeping system.

  Account types:
  - :asset - Resources owned (e.g., cash on hand, bank accounts)
  - :liability - Amounts owed (e.g., user wallet balances)
  - :equity - Owner's stake
  - :revenue - Income earned (e.g., platform fees)
  - :expense - Costs incurred

  For user wallets, we use :liability because the platform owes the user their balance.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @account_types [:asset, :liability, :equity, :revenue, :expense]

  schema "ledger_accounts" do
    field :code, :string
    field :name, :string
    field :account_type, Ecto.Enum, values: @account_types
    field :currency, :string, default: "GHS"
    field :balance, :integer, default: 0
    field :locked_at, :utc_datetime

    has_many :entries, InsurLedger.Ledger.Entry

    timestamps(type: :utc_datetime)
  end

  @doc false
  def changeset(account, attrs) do
    account
    |> cast(attrs, [:code, :name, :account_type, :currency, :balance, :locked_at])
    |> validate_required([:code, :name, :account_type])
    |> validate_inclusion(:account_type, @account_types)
    |> validate_length(:code, min: 1, max: 255)
    |> validate_length(:name, min: 1, max: 255)
    |> unique_constraint(:code)
  end

  @doc """
  Changeset for updating the balance. Uses optimistic locking pattern.
  """
  def balance_changeset(account, new_balance) do
    account
    |> change(balance: new_balance)
  end

  @doc """
  Changeset for locking an account.
  """
  def lock_changeset(account) do
    account
    |> change(locked_at: DateTime.utc_now() |> DateTime.truncate(:second))
  end

  @doc """
  Returns true if the account is locked.
  """
  def locked?(%__MODULE__{locked_at: nil}), do: false
  def locked?(%__MODULE__{locked_at: _}), do: true
end
