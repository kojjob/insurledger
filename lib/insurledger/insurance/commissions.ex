defmodule InsurLedger.Insurance.Commissions do
  @moduledoc """
  The Commissions context manages commission records for policy payments.

  Commissions are created when a policy payment is successfully processed.
  Each successful payment generates commissions for:
  - The agent who sold the policy
  - The broker organization
  - The platform (InsurLedger)

  Commission lifecycle:
  1. Payment success → Commissions created as :pending
  2. Ledger credit → Commissions marked as :credited
  3. Bank payout → Commissions marked as :settled
  4. Payment refund → Commissions marked as :reversed

  Key operations:
  - Create commissions from successful payment
  - Credit commissions to ledger accounts
  - Track settlement status
  - Reverse commissions on refund
  - Query commissions by recipient, status, date range
  """

  import Ecto.Query
  alias InsurLedger.Repo
  alias InsurLedger.Insurance.Commission
  alias InsurLedger.Insurance.PolicyPayment

  require Logger

  # ============================================================================
  # Private Helpers
  # ============================================================================

  # Convert Date to DateTime for query comparisons with utc_datetime fields
  defp date_to_datetime_start(nil), do: nil

  defp date_to_datetime_start(%Date{} = date) do
    DateTime.new!(date, ~T[00:00:00], "Etc/UTC")
  end

  defp date_to_datetime_start(%DateTime{} = datetime), do: datetime

  defp date_to_datetime_end(nil), do: nil

  defp date_to_datetime_end(%Date{} = date) do
    DateTime.new!(date, ~T[23:59:59], "Etc/UTC")
  end

  defp date_to_datetime_end(%DateTime{} = datetime), do: datetime

  # ============================================================================
  # Commission Creation
  # ============================================================================

  @doc """
  Creates commission records for a successful payment.

  This should be called when a payment is marked as successful.
  Creates separate commission records for agent, broker, and platform.

  ## Parameters
  - payment: The PolicyPayment struct with preloaded policy and policy's agent/broker

  ## Returns
  - {:ok, [commissions]} on success
  - {:error, reason} on failure
  """
  def create_commissions_for_payment(%PolicyPayment{} = payment) do
    if payment.status != :success do
      {:error, :payment_not_successful}
    else
      payment = Repo.preload(payment, [policy: [:agent, :broker]])
      policy = payment.policy

      commissions_data = [
        build_agent_commission(payment, policy),
        build_broker_commission(payment, policy),
        build_platform_commission(payment)
      ]

      Repo.transaction(fn ->
        Enum.map(commissions_data, fn data ->
          case create_commission(data) do
            {:ok, commission} -> commission
            {:error, changeset} -> Repo.rollback(changeset)
          end
        end)
      end)
    end
  end

  @doc """
  Creates a single commission record.

  ## Parameters
  - attrs: Map containing commission attributes

  ## Returns
  - {:ok, commission} on success
  - {:error, changeset} on validation failure
  """
  def create_commission(attrs) do
    %Commission{}
    |> Commission.create_changeset(attrs)
    |> Repo.insert()
  end

  # ============================================================================
  # Commission Status Management
  # ============================================================================

  @doc """
  Credits a commission to the recipient's ledger account.

  ## Parameters
  - commission: The Commission struct
  - ledger_entry_id: The ID of the ledger entry created

  ## Returns
  - {:ok, commission} on success
  - {:error, changeset} on failure
  """
  def credit_commission(%Commission{} = commission, ledger_entry_id) do
    commission
    |> Commission.credit_changeset(ledger_entry_id)
    |> Repo.update()
  end

  @doc """
  Credits multiple commissions in a transaction.

  ## Parameters
  - commissions: List of {commission, ledger_entry_id} tuples

  ## Returns
  - {:ok, [commissions]} on success
  - {:error, reason} on failure
  """
  def credit_commissions(commission_entries) when is_list(commission_entries) do
    Repo.transaction(fn ->
      Enum.map(commission_entries, fn {commission, ledger_entry_id} ->
        case credit_commission(commission, ledger_entry_id) do
          {:ok, credited} -> credited
          {:error, changeset} -> Repo.rollback(changeset)
        end
      end)
    end)
  end

  @doc """
  Marks a commission as settled after payout.

  ## Parameters
  - commission: The Commission struct
  - settlement_id: The ID of the settlement record

  ## Returns
  - {:ok, commission} on success
  - {:error, changeset} on failure
  """
  def settle_commission(%Commission{} = commission, settlement_id) do
    commission
    |> Commission.settle_changeset(settlement_id)
    |> Repo.update()
  end

  @doc """
  Settles multiple commissions in a transaction.

  ## Parameters
  - commissions: List of Commission structs
  - settlement_id: The ID of the settlement record

  ## Returns
  - {:ok, [commissions]} on success
  - {:error, reason} on failure
  """
  def settle_commissions(commissions, settlement_id) when is_list(commissions) do
    Repo.transaction(fn ->
      Enum.map(commissions, fn commission ->
        case settle_commission(commission, settlement_id) do
          {:ok, settled} -> settled
          {:error, changeset} -> Repo.rollback(changeset)
        end
      end)
    end)
  end

  @doc """
  Reverses a commission due to payment refund.

  ## Parameters
  - commission: The Commission struct
  - reason: The reason for reversal

  ## Returns
  - {:ok, commission} on success
  - {:error, changeset} on failure
  """
  def reverse_commission(%Commission{} = commission, reason) do
    commission
    |> Commission.reverse_changeset(reason)
    |> Repo.update()
  end

  @doc """
  Reverses all commissions for a payment.

  Called when a payment is refunded.

  ## Parameters
  - payment_id: The ID of the PolicyPayment
  - reason: The reason for reversal

  ## Returns
  - {:ok, [commissions]} on success
  - {:error, reason} on failure
  """
  def reverse_commissions_for_payment(payment_id, reason) do
    commissions =
      from(c in Commission,
        where: c.policy_payment_id == ^payment_id,
        where: c.status in [:pending, :credited]
      )
      |> Repo.all()

    Repo.transaction(fn ->
      Enum.map(commissions, fn commission ->
        case reverse_commission(commission, reason) do
          {:ok, reversed} -> reversed
          {:error, changeset} -> Repo.rollback(changeset)
        end
      end)
    end)
  end

  # ============================================================================
  # Commission Queries
  # ============================================================================

  @doc """
  Gets a commission by ID.

  Returns nil if not found.
  """
  def get_commission(id) do
    Repo.get(Commission, id)
  end

  @doc """
  Gets a commission by ID.

  Raises Ecto.NoResultsError if not found.
  """
  def get_commission!(id) do
    Repo.get!(Commission, id)
  end

  @doc """
  Gets a commission with preloaded associations.

  ## Options
  - :preload - List of associations to preload (default: [])
  """
  def get_commission_with_preloads(id, opts \\ []) do
    preloads = Keyword.get(opts, :preload, [])

    Commission
    |> Repo.get(id)
    |> case do
      nil -> nil
      commission -> Repo.preload(commission, preloads)
    end
  end

  @doc """
  Lists commissions for a payment.

  ## Options
  - :status - Filter by status
  """
  def list_commissions_for_payment(payment_id, opts \\ []) do
    status = Keyword.get(opts, :status)

    query =
      from c in Commission,
        where: c.policy_payment_id == ^payment_id,
        order_by: [asc: c.recipient_type]

    query =
      if status do
        where(query, [c], c.status == ^status)
      else
        query
      end

    Repo.all(query)
  end

  @doc """
  Lists commissions for a policy.

  ## Options
  - :status - Filter by status
  - :recipient_type - Filter by recipient type
  """
  def list_commissions_for_policy(policy_id, opts \\ []) do
    status = Keyword.get(opts, :status)
    recipient_type = Keyword.get(opts, :recipient_type)

    query =
      from c in Commission,
        where: c.policy_id == ^policy_id,
        order_by: [desc: c.inserted_at]

    query =
      if status do
        where(query, [c], c.status == ^status)
      else
        query
      end

    query =
      if recipient_type do
        where(query, [c], c.recipient_type == ^recipient_type)
      else
        query
      end

    Repo.all(query)
  end

  @doc """
  Lists commissions for a recipient (agent, broker, or platform).

  ## Parameters
  - recipient_type: :agent, :broker, or :platform
  - recipient_id: The ID of the recipient

  ## Options
  - :status - Filter by status
  - :start_date - Filter from date
  - :end_date - Filter to date
  - :limit - Maximum number of results
  - :offset - Number of records to skip
  """
  def list_commissions_for_recipient(recipient_type, recipient_id, opts \\ []) do
    status = Keyword.get(opts, :status)
    start_date = Keyword.get(opts, :start_date) |> date_to_datetime_start()
    end_date = Keyword.get(opts, :end_date) |> date_to_datetime_end()
    limit = Keyword.get(opts, :limit, 100)
    offset = Keyword.get(opts, :offset, 0)

    query =
      from c in Commission,
        where: c.recipient_type == ^recipient_type,
        where: c.recipient_id == ^recipient_id,
        order_by: [desc: c.inserted_at],
        limit: ^limit,
        offset: ^offset

    query =
      if status do
        where(query, [c], c.status == ^status)
      else
        query
      end

    query =
      if start_date do
        where(query, [c], c.inserted_at >= ^start_date)
      else
        query
      end

    query =
      if end_date do
        where(query, [c], c.inserted_at <= ^end_date)
      else
        query
      end

    Repo.all(query)
  end

  @doc """
  Lists credited commissions ready for settlement.

  ## Parameters
  - recipient_type: :agent, :broker, or :platform
  - recipient_id: The ID of the recipient

  ## Options
  - :currency - Filter by currency
  - :limit - Maximum number of results
  """
  def list_settleable_commissions(recipient_type, recipient_id, opts \\ []) do
    currency = Keyword.get(opts, :currency)
    limit = Keyword.get(opts, :limit, 100)

    query =
      from c in Commission,
        where: c.recipient_type == ^recipient_type,
        where: c.recipient_id == ^recipient_id,
        where: c.status == :credited,
        order_by: [asc: c.credited_at],
        limit: ^limit

    query =
      if currency do
        where(query, [c], c.currency == ^currency)
      else
        query
      end

    Repo.all(query)
  end

  @doc """
  Lists all pending commissions (for batch crediting).

  ## Options
  - :limit - Maximum number of results
  """
  def list_pending_commissions(opts \\ []) do
    limit = Keyword.get(opts, :limit, 100)

    from(c in Commission,
      where: c.status == :pending,
      order_by: [asc: c.inserted_at],
      limit: ^limit,
      preload: [:policy_payment, :policy]
    )
    |> Repo.all()
  end

  # ============================================================================
  # Commission Statistics
  # ============================================================================

  @doc """
  Gets commission totals for a recipient.

  ## Parameters
  - recipient_type: :agent, :broker, or :platform
  - recipient_id: The ID of the recipient

  ## Options
  - :start_date - Filter from date
  - :end_date - Filter to date
  - :currency - Filter by currency

  ## Returns
  Map with totals by status:
  %{
    pending: 0,
    credited: 0,
    settled: 0,
    reversed: 0,
    total_earned: 0  # credited + settled
  }
  """
  def get_commission_totals(recipient_type, recipient_id, opts \\ []) do
    start_date = Keyword.get(opts, :start_date) |> date_to_datetime_start()
    end_date = Keyword.get(opts, :end_date) |> date_to_datetime_end()
    currency = Keyword.get(opts, :currency)

    query =
      from c in Commission,
        where: c.recipient_type == ^recipient_type,
        where: c.recipient_id == ^recipient_id,
        group_by: c.status,
        select: {c.status, sum(c.amount)}

    query =
      if start_date do
        where(query, [c], c.inserted_at >= ^start_date)
      else
        query
      end

    query =
      if end_date do
        where(query, [c], c.inserted_at <= ^end_date)
      else
        query
      end

    query =
      if currency do
        where(query, [c], c.currency == ^currency)
      else
        query
      end

    results =
      Repo.all(query)
      |> Enum.into(%{})

    pending = Map.get(results, :pending, 0) || 0
    credited = Map.get(results, :credited, 0) || 0
    settled = Map.get(results, :settled, 0) || 0
    reversed = Map.get(results, :reversed, 0) || 0

    %{
      pending: pending,
      credited: credited,
      settled: settled,
      reversed: reversed,
      total_earned: credited + settled,
      available_for_settlement: credited
    }
  end

  @doc """
  Gets commission statistics for a recipient over time.

  ## Parameters
  - recipient_type: :agent, :broker, or :platform
  - recipient_id: The ID of the recipient

  ## Options
  - :start_date - Filter from date (required)
  - :end_date - Filter to date (required)
  - :granularity - :day, :week, or :month (default: :day)

  ## Returns
  List of maps with date and amount fields
  """
  def get_commission_trend(recipient_type, recipient_id, opts \\ []) do
    start_date = Keyword.fetch!(opts, :start_date) |> date_to_datetime_start()
    end_date = Keyword.fetch!(opts, :end_date) |> date_to_datetime_end()
    granularity = Keyword.get(opts, :granularity, :day)

    date_trunc = case granularity do
      :day -> "day"
      :week -> "week"
      :month -> "month"
    end

    # Use positional GROUP BY to avoid PostgreSQL expression matching issues
    # PostgreSQL allows GROUP BY 1 to reference the first SELECT column
    from(c in Commission,
      where: c.recipient_type == ^recipient_type,
      where: c.recipient_id == ^recipient_id,
      where: c.status in [:credited, :settled],
      where: c.inserted_at >= ^start_date,
      where: c.inserted_at <= ^end_date,
      group_by: fragment("1"),
      order_by: fragment("1"),
      select: %{
        date: fragment("date_trunc(?, ?)", ^date_trunc, c.inserted_at),
        amount: sum(c.amount),
        count: count(c.id)
      }
    )
    |> Repo.all()
  end

  @doc """
  Gets total commission count for a recipient.

  ## Options
  - :status - Filter by status
  """
  def count_commissions_for_recipient(recipient_type, recipient_id, opts \\ []) do
    status = Keyword.get(opts, :status)

    query =
      from c in Commission,
        where: c.recipient_type == ^recipient_type,
        where: c.recipient_id == ^recipient_id

    query =
      if status do
        where(query, [c], c.status == ^status)
      else
        query
      end

    Repo.aggregate(query, :count)
  end

  @doc """
  Gets commission summary for a policy.

  Returns map with totals for each recipient type.
  """
  def get_policy_commission_summary(policy_id) do
    from(c in Commission,
      where: c.policy_id == ^policy_id,
      where: c.status != :reversed,
      group_by: c.recipient_type,
      select: {c.recipient_type, sum(c.amount)}
    )
    |> Repo.all()
    |> Enum.into(%{})
  end

  @doc """
  Gets the total amount available for settlement for a recipient.

  ## Parameters
  - recipient_type: :agent, :broker, or :platform
  - recipient_id: The ID of the recipient

  ## Options
  - :currency - Filter by currency
  """
  def get_available_for_settlement(recipient_type, recipient_id, opts \\ []) do
    currency = Keyword.get(opts, :currency)

    query =
      from c in Commission,
        where: c.recipient_type == ^recipient_type,
        where: c.recipient_id == ^recipient_id,
        where: c.status == :credited

    query =
      if currency do
        where(query, [c], c.currency == ^currency)
      else
        query
      end

    Repo.aggregate(query, :sum, :amount) || 0
  end

  # ============================================================================
  # Private Helpers
  # ============================================================================

  defp build_agent_commission(payment, policy) do
    %{
      policy_payment_id: payment.id,
      policy_id: policy.id,
      recipient_type: :agent,
      recipient_id: policy.agent_id,
      amount: payment.agent_commission_amount,
      currency: payment.currency,
      rate: policy.agent_commission_rate,
      base_amount: payment.amount
    }
  end

  defp build_broker_commission(payment, policy) do
    %{
      policy_payment_id: payment.id,
      policy_id: policy.id,
      recipient_type: :broker,
      recipient_id: policy.broker_id,
      amount: payment.broker_commission_amount,
      currency: payment.currency,
      rate: policy.broker_commission_rate,
      base_amount: payment.amount
    }
  end

  defp build_platform_commission(payment) do
    # Platform commission doesn't have a recipient_id in the traditional sense
    # We use a fixed UUID or nil - adjust based on your architecture
    platform_id = Application.get_env(:insurledger, :platform_account_id, Ecto.UUID.generate())
    platform_rate = Application.get_env(:insurledger, :platform_fee_percentage, Decimal.new("2.0"))

    %{
      policy_payment_id: payment.id,
      policy_id: payment.policy_id,
      recipient_type: :platform,
      recipient_id: platform_id,
      amount: payment.platform_fee_amount,
      currency: payment.currency,
      rate: platform_rate,
      base_amount: payment.amount
    }
  end
end
