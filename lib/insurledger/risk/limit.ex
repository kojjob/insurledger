defmodule InsurLedger.Risk.Limit do
  @moduledoc """
  Per-user configurable transaction limits.

  All monetary values are stored in **pesewas** (1 GHS = 100 pesewas).

  ## Default Limits

  | Limit Type               | Default (Pesewas) | Default (GHS) |
  |--------------------------|-------------------|---------------|
  | Single transaction       | 500,000           | 5,000         |
  | Daily                    | 2,000,000         | 20,000        |
  | Weekly                   | 10,000,000        | 100,000       |
  | Monthly                  | 50,000,000        | 500,000       |
  | P2P single               | 200,000           | 2,000         |
  | P2P daily                | 500,000           | 5,000         |
  | Cross-border daily       | 500,000           | 5,000         |
  | Cross-border monthly     | 5,000,000         | 50,000        |

  ## Premium Users
  Premium users (is_premium: true) may have higher limits via limit_multiplier.

  ## KYC Verification
  Unverified users (is_kyc_verified: false) are subject to stricter limits.
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias InsurLedger.Accounts.User

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  # Default limits in pesewas
  @default_single_transaction 500_000       # 5,000 GHS
  @default_daily 2_000_000                  # 20,000 GHS
  @default_weekly 10_000_000                # 100,000 GHS
  @default_monthly 50_000_000               # 500,000 GHS
  @default_daily_count 50
  @default_weekly_count 200
  @default_p2p_single 200_000               # 2,000 GHS
  @default_p2p_daily 500_000                # 5,000 GHS
  @default_cross_border_daily 500_000       # 5,000 GHS
  @default_cross_border_monthly 5_000_000   # 50,000 GHS

  schema "risk_limits" do
    belongs_to :user, User

    # Transaction amount limits (in pesewas)
    field :single_transaction_limit, :integer, default: @default_single_transaction
    field :daily_limit, :integer, default: @default_daily
    field :weekly_limit, :integer, default: @default_weekly
    field :monthly_limit, :integer, default: @default_monthly

    # Transaction count limits
    field :daily_transaction_count, :integer, default: @default_daily_count
    field :weekly_transaction_count, :integer, default: @default_weekly_count

    # P2P-specific limits (usually lower)
    field :p2p_single_limit, :integer, default: @default_p2p_single
    field :p2p_daily_limit, :integer, default: @default_p2p_daily

    # Cross-border limits
    field :cross_border_daily_limit, :integer, default: @default_cross_border_daily
    field :cross_border_monthly_limit, :integer, default: @default_cross_border_monthly

    # Special flags
    field :is_high_risk, :boolean, default: false
    field :is_kyc_verified, :boolean, default: false
    field :is_premium, :boolean, default: false

    # Manual overrides by admin
    field :limit_multiplier, :decimal, default: Decimal.new("1.0")
    field :override_reason, :string
    field :override_expires_at, :utc_datetime

    timestamps(type: :utc_datetime_usec)
  end

  @doc """
  Creates a changeset for user risk limits.
  """
  def changeset(limit \\ %__MODULE__{}, attrs) do
    limit
    |> cast(attrs, [
      :user_id,
      :single_transaction_limit, :daily_limit, :weekly_limit, :monthly_limit,
      :daily_transaction_count, :weekly_transaction_count,
      :p2p_single_limit, :p2p_daily_limit,
      :cross_border_daily_limit, :cross_border_monthly_limit,
      :is_high_risk, :is_kyc_verified, :is_premium,
      :limit_multiplier, :override_reason, :override_expires_at
    ])
    |> validate_required([:user_id])
    |> validate_positive_limits()
    |> validate_limit_hierarchy()
    |> unique_constraint(:user_id)
    |> foreign_key_constraint(:user_id)
  end

  @doc """
  Creates a changeset for admin overrides.
  """
  def override_changeset(limit, attrs) do
    limit
    |> cast(attrs, [:limit_multiplier, :override_reason, :override_expires_at])
    |> validate_required([:limit_multiplier, :override_reason])
    |> validate_number(:limit_multiplier, greater_than: 0, less_than_or_equal_to: 10)
  end

  # Validates all limit fields are positive
  defp validate_positive_limits(changeset) do
    limit_fields = [
      :single_transaction_limit, :daily_limit, :weekly_limit, :monthly_limit,
      :daily_transaction_count, :weekly_transaction_count,
      :p2p_single_limit, :p2p_daily_limit,
      :cross_border_daily_limit, :cross_border_monthly_limit
    ]

    Enum.reduce(limit_fields, changeset, fn field, cs ->
      validate_number(cs, field, greater_than: 0)
    end)
  end

  # Validates daily < weekly < monthly limits
  defp validate_limit_hierarchy(changeset) do
    daily = get_field(changeset, :daily_limit)
    weekly = get_field(changeset, :weekly_limit)
    monthly = get_field(changeset, :monthly_limit)

    cond do
      daily && weekly && daily > weekly ->
        add_error(changeset, :daily_limit, "must be less than or equal to weekly limit")

      weekly && monthly && weekly > monthly ->
        add_error(changeset, :weekly_limit, "must be less than or equal to monthly limit")

      true ->
        changeset
    end
  end

  @doc """
  Calculates the effective limit considering the multiplier.

  ## Example

      iex> effective_limit(%Limit{daily_limit: 2_000_000, limit_multiplier: Decimal.new("1.5")}, :daily_limit)
      3_000_000
  """
  def effective_limit(%__MODULE__{} = limit, field) when is_atom(field) do
    base_limit = Map.get(limit, field)
    multiplier = limit.limit_multiplier || Decimal.new("1.0")

    base_limit
    |> Decimal.new()
    |> Decimal.mult(multiplier)
    |> Decimal.round(0)
    |> Decimal.to_integer()
  end

  @doc """
  Checks if the override has expired.
  """
  def override_expired?(%__MODULE__{override_expires_at: nil}), do: false
  def override_expired?(%__MODULE__{override_expires_at: expires_at}) do
    DateTime.compare(DateTime.utc_now(), expires_at) == :gt
  end

  @doc "Returns the default single transaction limit."
  def default_single_transaction_limit, do: @default_single_transaction

  @doc "Returns the default daily limit."
  def default_daily_limit, do: @default_daily
end
