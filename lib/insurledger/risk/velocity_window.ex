defmodule InsurLedger.Risk.VelocityWindow do
  @moduledoc """
  Rolling window aggregates for velocity tracking.

  Tracks transaction volume over time periods to enforce rate limits.

  ## Window Types

  - "daily" - Aggregates for a single day (key format: "2024-12-24")
  - "weekly" - Aggregates for a week (key format: "2024-W52")
  - "monthly" - Aggregates for a month (key format: "2024-12")

  ## Tracked Metrics

  All amounts are in **pesewas**.

  - total_amount: Sum of all transaction amounts
  - transaction_count: Number of transactions
  - p2p_amount/p2p_count: P2P-specific metrics
  - cross_border_amount/cross_border_count: Cross-border specific metrics
  - largest_transaction: Maximum single transaction amount
  - unique_recipients: List of unique recipient identifiers
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias InsurLedger.Accounts.User

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @window_types ~w(daily weekly monthly)

  schema "velocity_windows" do
    belongs_to :user, User

    field :window_type, :string
    field :window_key, :string

    # Aggregated values (in pesewas)
    field :total_amount, :integer, default: 0
    field :transaction_count, :integer, default: 0
    field :p2p_amount, :integer, default: 0
    field :p2p_count, :integer, default: 0
    field :cross_border_amount, :integer, default: 0
    field :cross_border_count, :integer, default: 0

    # Track high-value transactions
    field :largest_transaction, :integer, default: 0
    field :unique_recipients, {:array, :string}, default: []

    timestamps(type: :utc_datetime_usec)
  end

  @doc """
  Creates a changeset for a velocity window.
  """
  def changeset(window \\ %__MODULE__{}, attrs) do
    window
    |> cast(attrs, [
      :user_id, :window_type, :window_key,
      :total_amount, :transaction_count,
      :p2p_amount, :p2p_count,
      :cross_border_amount, :cross_border_count,
      :largest_transaction, :unique_recipients
    ])
    |> validate_required([:user_id, :window_type, :window_key])
    |> validate_inclusion(:window_type, @window_types)
    |> validate_window_key_format()
    |> validate_non_negative_amounts()
    |> unique_constraint([:user_id, :window_type, :window_key])
    |> foreign_key_constraint(:user_id)
  end

  @doc """
  Creates a changeset for incrementing aggregates.
  Used by upsert operations.
  """
  def increment_changeset(window, attrs) do
    window
    |> cast(attrs, [
      :total_amount, :transaction_count,
      :p2p_amount, :p2p_count,
      :cross_border_amount, :cross_border_count,
      :largest_transaction, :unique_recipients
    ])
    |> validate_non_negative_amounts()
  end

  # Validates window_key format matches window_type
  defp validate_window_key_format(changeset) do
    window_type = get_field(changeset, :window_type)
    window_key = get_field(changeset, :window_key)

    if window_type && window_key do
      pattern = window_key_pattern(window_type)

      if Regex.match?(pattern, window_key) do
        changeset
      else
        add_error(changeset, :window_key, "invalid format for #{window_type} window")
      end
    else
      changeset
    end
  end

  defp window_key_pattern("daily"), do: ~r/^\d{4}-\d{2}-\d{2}$/
  defp window_key_pattern("weekly"), do: ~r/^\d{4}-W\d{2}$/
  defp window_key_pattern("monthly"), do: ~r/^\d{4}-\d{2}$/
  defp window_key_pattern(_), do: ~r/.+/

  # Validates all amount fields are non-negative
  defp validate_non_negative_amounts(changeset) do
    amount_fields = [
      :total_amount, :transaction_count,
      :p2p_amount, :p2p_count,
      :cross_border_amount, :cross_border_count,
      :largest_transaction
    ]

    Enum.reduce(amount_fields, changeset, fn field, cs ->
      validate_number(cs, field, greater_than_or_equal_to: 0)
    end)
  end

  # Window key generation helpers

  @doc """
  Generates the window key for a given date and window type.

  ## Examples

      iex> window_key(:daily, ~D[2024-12-24])
      "2024-12-24"

      iex> window_key(:weekly, ~D[2024-12-24])
      "2024-W52"

      iex> window_key(:monthly, ~D[2024-12-24])
      "2024-12"
  """
  def window_key(:daily, %Date{} = date) do
    Date.to_iso8601(date)
  end

  def window_key(:weekly, %Date{} = date) do
    {year, week} = :calendar.iso_week_number({date.year, date.month, date.day})
    "#{year}-W#{String.pad_leading(Integer.to_string(week), 2, "0")}"
  end

  def window_key(:monthly, %Date{} = date) do
    "#{date.year}-#{String.pad_leading(Integer.to_string(date.month), 2, "0")}"
  end

  def window_key(type, %DateTime{} = datetime) when is_atom(type) do
    window_key(type, DateTime.to_date(datetime))
  end

  @doc """
  Returns the current window key for each window type.
  """
  def current_window_keys do
    today = Date.utc_today()

    %{
      daily: window_key(:daily, today),
      weekly: window_key(:weekly, today),
      monthly: window_key(:monthly, today)
    }
  end

  @doc "Returns valid window types."
  def window_types, do: @window_types
end
