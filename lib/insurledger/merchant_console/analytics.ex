defmodule InsurLedger.MerchantConsole.Analytics do
  @moduledoc """
  Analytics module for merchant dashboard insights.

  Provides analytics functions for:
  - Period-based stats with comparison
  - Daily revenue trends
  - Failed transaction analysis
  - Fees breakdown
  - Settlement information
  - Month-to-date totals
  - Action items (pending issues)
  - Customer insights
  """

  import Ecto.Query, warn: false
  alias InsurLedger.Repo
  alias InsurLedger.MerchantConsole.MerchantPayment

  @fee_percentage 2.5  # Default fee percentage, can be made configurable per merchant

  # ============================================================================
  # Feature 1: Date Range Filtering
  # ============================================================================

  @doc """
  Gets stats for a specific time period.

  ## Periods
  - `:today` - Current day
  - `:week` - Last 7 days
  - `:month` - Last 30 days
  - `:custom` - Custom date range (requires start_date and end_date)

  ## Returns
  ```elixir
  %{
    period: :today,
    current: %{total: 50000, count: 25, average: 2000}
  }
  ```
  """
  def get_stats_for_period(merchant_id, period, opts \\ []) do
    {start_date, end_date} = period_to_dates(period, opts)

    query =
      from(p in MerchantPayment,
        where: p.merchant_id == ^merchant_id,
        where: p.status == :completed,
        where: p.inserted_at >= ^start_date,
        where: p.inserted_at <= ^end_date,
        select: %{
          total: coalesce(sum(p.amount), 0),
          count: count(p.id)
        }
      )

    result = Repo.one(query)

    average =
      if result.count > 0 do
        div(result.total, result.count)
      else
        0
      end

    %{
      period: period,
      current: %{
        total: result.total,
        count: result.count,
        average: average
      }
    }
  end

  @doc """
  Gets stats with comparison to previous period.

  ## Returns
  ```elixir
  %{
    current: %{total: 50000, count: 25, average: 2000},
    previous: %{total: 45000, count: 22, average: 2045},
    change_percent: 11.1,
    trend: :up
  }
  ```
  """
  def get_comparison_stats(merchant_id, period, opts \\ []) do
    {current_start, current_end} = period_to_dates(period, opts)
    {prev_start, prev_end} = previous_period_dates(period, opts)

    current_stats = get_period_stats(merchant_id, current_start, current_end)
    previous_stats = get_period_stats(merchant_id, prev_start, prev_end)

    change_percent = calculate_change_percent(current_stats.total, previous_stats.total)
    trend = determine_trend(change_percent)

    %{
      current: current_stats,
      previous: previous_stats,
      change_percent: change_percent,
      trend: trend
    }
  end

  # ============================================================================
  # Feature 2: Revenue Trend Chart
  # ============================================================================

  @doc """
  Gets daily revenue data for chart visualization.

  ## Options
  - `:days` - Number of days to include (default: 7)

  ## Returns
  ```elixir
  [
    %{date: ~D[2024-12-20], total: 15000, count: 5},
    %{date: ~D[2024-12-21], total: 20000, count: 8},
    ...
  ]
  ```
  """
  def get_daily_revenue(merchant_id, opts \\ []) do
    days = Keyword.get(opts, :days, 7)
    today = Date.utc_today()
    start_date = Date.add(today, -(days - 1))

    # Get all dates in range
    dates = Date.range(start_date, today) |> Enum.to_list()

    # Query daily totals
    query =
      from(p in MerchantPayment,
        where: p.merchant_id == ^merchant_id,
        where: p.status == :completed,
        where: fragment("DATE(?) >= ?", p.inserted_at, ^start_date),
        where: fragment("DATE(?) <= ?", p.inserted_at, ^today),
        group_by: fragment("DATE(?)", p.inserted_at),
        select: %{
          date: fragment("DATE(?)", p.inserted_at),
          total: sum(p.amount),
          count: count(p.id)
        }
      )

    daily_data = Repo.all(query) |> Enum.map(fn row -> {row.date, row} end) |> Map.new()

    # Fill in missing dates with zero values
    Enum.map(dates, fn date ->
      case Map.get(daily_data, date) do
        nil -> %{date: date, total: 0, count: 0}
        data -> %{date: data.date, total: data.total, count: data.count}
      end
    end)
  end

  # ============================================================================
  # Feature 3: Failed Transactions
  # ============================================================================

  @doc """
  Gets failed transaction statistics with reason breakdown.

  ## Returns
  ```elixir
  %{
    count: 5,
    total: 25000,
    reasons: %{"Insufficient funds" => 3, "Timeout" => 2}
  }
  ```
  """
  def get_failed_transaction_stats(merchant_id, period, opts \\ []) do
    {start_date, end_date} = period_to_dates(period, opts)

    query =
      from(p in MerchantPayment,
        where: p.merchant_id == ^merchant_id,
        where: p.status == :failed,
        where: p.inserted_at >= ^start_date,
        where: p.inserted_at <= ^end_date,
        select: %{
          count: count(p.id),
          total: coalesce(sum(p.amount), 0)
        }
      )

    result = Repo.one(query)

    # Get reason breakdown
    reason_query =
      from(p in MerchantPayment,
        where: p.merchant_id == ^merchant_id,
        where: p.status == :failed,
        where: p.inserted_at >= ^start_date,
        where: p.inserted_at <= ^end_date,
        where: not is_nil(p.error_message),
        group_by: p.error_message,
        select: {p.error_message, count(p.id)}
      )

    reasons = Repo.all(reason_query) |> Map.new()

    %{
      count: result.count,
      total: result.total,
      reasons: reasons
    }
  end

  # ============================================================================
  # Feature 4: Fees Breakdown
  # ============================================================================

  @doc """
  Calculates fees breakdown for the period.

  ## Returns
  ```elixir
  %{
    gross: 100000,
    fees: 2500,
    net: 97500,
    fee_percentage: 2.5
  }
  ```
  """
  def get_fees_breakdown(merchant_id, period, opts \\ []) do
    {start_date, end_date} = period_to_dates(period, opts)

    query =
      from(p in MerchantPayment,
        where: p.merchant_id == ^merchant_id,
        where: p.status == :completed,
        where: p.inserted_at >= ^start_date,
        where: p.inserted_at <= ^end_date,
        select: coalesce(sum(p.amount), 0)
      )

    gross = Repo.one(query)
    fees = calculate_fees(gross)
    net = gross - fees

    %{
      gross: gross,
      fees: fees,
      net: net,
      fee_percentage: if(gross > 0, do: @fee_percentage, else: 0.0)
    }
  end

  # ============================================================================
  # Feature 5: Settlement Status
  # ============================================================================

  @doc """
  Gets settlement information for the merchant.

  ## Returns
  ```elixir
  %{
    pending_amount: 50000,
    last_settlement: ~D[2024-12-20],
    next_settlement: ~D[2024-12-27],
    status: :scheduled
  }
  ```
  """
  def get_settlement_info(merchant_id) do
    # Calculate pending amount from unsettled completed transactions
    pending_query =
      from(p in MerchantPayment,
        where: p.merchant_id == ^merchant_id,
        where: p.status == :completed,
        # In a real system, you'd track which payments have been settled
        # For now, we'll assume payments from the last 7 days are pending
        where: p.completed_at >= ^DateTime.add(DateTime.utc_now(), -7, :day),
        select: coalesce(sum(p.amount), 0)
      )

    pending_amount = Repo.one(pending_query)
    pending_after_fees = pending_amount - calculate_fees(pending_amount)

    # Calculate next settlement date (next business day after 7 days)
    today = Date.utc_today()
    next_settlement = calculate_next_settlement_date(today)

    # Determine status based on pending amount
    status =
      cond do
        pending_after_fees == 0 -> :none
        Date.compare(today, next_settlement) == :eq -> :processing
        true -> :scheduled
      end

    %{
      pending_amount: pending_after_fees,
      last_settlement: Date.add(today, -7),  # Placeholder - would come from settlements table
      next_settlement: next_settlement,
      status: status
    }
  end

  # ============================================================================
  # Feature 6: Month-to-Date Totals
  # ============================================================================

  @doc """
  Gets month-to-date statistics.

  ## Returns
  ```elixir
  %{
    mtd_total: 500000,
    mtd_count: 150,
    daily_average: 16666
  }
  ```
  """
  def get_mtd_stats(merchant_id) do
    today = Date.utc_today()
    month_start = Date.beginning_of_month(today)
    day_of_month = today.day

    start_datetime = DateTime.new!(month_start, ~T[00:00:00], "Etc/UTC")
    end_datetime = DateTime.utc_now()

    query =
      from(p in MerchantPayment,
        where: p.merchant_id == ^merchant_id,
        where: p.status == :completed,
        where: p.inserted_at >= ^start_datetime,
        where: p.inserted_at <= ^end_datetime,
        select: %{
          total: coalesce(sum(p.amount), 0),
          count: count(p.id)
        }
      )

    result = Repo.one(query)

    daily_average =
      if day_of_month > 0 do
        div(result.total, day_of_month)
      else
        0
      end

    %{
      mtd_total: result.total,
      mtd_count: result.count,
      daily_average: daily_average
    }
  end

  # ============================================================================
  # Feature 7: Action Items
  # ============================================================================

  @doc """
  Gets action items requiring merchant attention.

  ## Returns
  ```elixir
  [
    %{type: :pending_payment, count: 3, priority: :high},
    %{type: :failed_payment, count: 2, priority: :medium},
    ...
  ]
  ```
  """
  def get_action_items(merchant_id) do
    items = []

    # Check for pending payments (older than 1 hour)
    pending_count = count_old_pending_payments(merchant_id)
    items = if pending_count > 0 do
      priority = if pending_count > 5, do: :high, else: :medium
      [%{type: :pending_payment, count: pending_count, priority: priority} | items]
    else
      items
    end

    # Check for recent failed payments
    failed_count = count_recent_failed_payments(merchant_id)
    items = if failed_count > 0 do
      priority = if failed_count > 3, do: :high, else: :low
      [%{type: :failed_payment, count: failed_count, priority: priority} | items]
    else
      items
    end

    Enum.sort_by(items, fn item ->
      case item.priority do
        :high -> 0
        :medium -> 1
        :low -> 2
      end
    end)
  end

  # ============================================================================
  # Feature 8: Customer Insights
  # ============================================================================

  @doc """
  Gets customer insights for the period.

  ## Returns
  ```elixir
  %{
    unique_customers: 45,
    new_customers: 12,
    repeat_rate: 0.27,
    top_customers: [
      %{phone: "+233244***123", total: 15000, count: 5},
      ...
    ]
  }
  ```
  """
  def get_customer_insights(merchant_id, period, opts \\ []) do
    {start_date, end_date} = period_to_dates(period, opts)

    # Unique customers in period
    unique_query =
      from(p in MerchantPayment,
        where: p.merchant_id == ^merchant_id,
        where: p.status == :completed,
        where: p.inserted_at >= ^start_date,
        where: p.inserted_at <= ^end_date,
        select: count(p.customer_phone, :distinct)
      )

    unique_customers = Repo.one(unique_query) || 0

    # New customers (first transaction in period)
    new_customers = count_new_customers(merchant_id, start_date, end_date)

    # Repeat rate
    repeat_rate =
      if unique_customers > 0 do
        repeat_count = unique_customers - new_customers
        Float.round(repeat_count / unique_customers, 2)
      else
        0.0
      end

    # Top customers by total amount
    top_customers = get_top_customers(merchant_id, start_date, end_date, 5)

    %{
      unique_customers: unique_customers,
      new_customers: max(new_customers, 0),
      repeat_rate: max(repeat_rate, 0.0),
      top_customers: top_customers
    }
  end

  # ============================================================================
  # Private Helpers
  # ============================================================================

  defp period_to_dates(:today, _opts) do
    today = Date.utc_today()
    start_datetime = DateTime.new!(today, ~T[00:00:00], "Etc/UTC")
    end_datetime = DateTime.new!(today, ~T[23:59:59], "Etc/UTC")
    {start_datetime, end_datetime}
  end

  defp period_to_dates(:week, _opts) do
    today = Date.utc_today()
    start_date = Date.add(today, -6)
    start_datetime = DateTime.new!(start_date, ~T[00:00:00], "Etc/UTC")
    end_datetime = DateTime.new!(today, ~T[23:59:59], "Etc/UTC")
    {start_datetime, end_datetime}
  end

  defp period_to_dates(:month, _opts) do
    today = Date.utc_today()
    start_date = Date.add(today, -29)
    start_datetime = DateTime.new!(start_date, ~T[00:00:00], "Etc/UTC")
    end_datetime = DateTime.new!(today, ~T[23:59:59], "Etc/UTC")
    {start_datetime, end_datetime}
  end

  defp period_to_dates(:custom, opts) do
    start_date = Keyword.fetch!(opts, :start_date)
    end_date = Keyword.fetch!(opts, :end_date)
    start_datetime = DateTime.new!(start_date, ~T[00:00:00], "Etc/UTC")
    end_datetime = DateTime.new!(end_date, ~T[23:59:59], "Etc/UTC")
    {start_datetime, end_datetime}
  end

  defp previous_period_dates(:today, _opts) do
    yesterday = Date.add(Date.utc_today(), -1)
    start_datetime = DateTime.new!(yesterday, ~T[00:00:00], "Etc/UTC")
    end_datetime = DateTime.new!(yesterday, ~T[23:59:59], "Etc/UTC")
    {start_datetime, end_datetime}
  end

  defp previous_period_dates(:week, _opts) do
    today = Date.utc_today()
    prev_end = Date.add(today, -7)
    prev_start = Date.add(prev_end, -6)
    start_datetime = DateTime.new!(prev_start, ~T[00:00:00], "Etc/UTC")
    end_datetime = DateTime.new!(prev_end, ~T[23:59:59], "Etc/UTC")
    {start_datetime, end_datetime}
  end

  defp previous_period_dates(:month, _opts) do
    today = Date.utc_today()
    prev_end = Date.add(today, -30)
    prev_start = Date.add(prev_end, -29)
    start_datetime = DateTime.new!(prev_start, ~T[00:00:00], "Etc/UTC")
    end_datetime = DateTime.new!(prev_end, ~T[23:59:59], "Etc/UTC")
    {start_datetime, end_datetime}
  end

  defp previous_period_dates(:custom, opts) do
    start_date = Keyword.fetch!(opts, :start_date)
    end_date = Keyword.fetch!(opts, :end_date)
    days = Date.diff(end_date, start_date)
    prev_end = Date.add(start_date, -1)
    prev_start = Date.add(prev_end, -days)
    start_datetime = DateTime.new!(prev_start, ~T[00:00:00], "Etc/UTC")
    end_datetime = DateTime.new!(prev_end, ~T[23:59:59], "Etc/UTC")
    {start_datetime, end_datetime}
  end

  defp get_period_stats(merchant_id, start_date, end_date) do
    query =
      from(p in MerchantPayment,
        where: p.merchant_id == ^merchant_id,
        where: p.status == :completed,
        where: p.inserted_at >= ^start_date,
        where: p.inserted_at <= ^end_date,
        select: %{
          total: coalesce(sum(p.amount), 0),
          count: count(p.id)
        }
      )

    result = Repo.one(query)

    average =
      if result.count > 0 do
        div(result.total, result.count)
      else
        0
      end

    %{
      total: result.total,
      count: result.count,
      average: average
    }
  end

  defp calculate_change_percent(_current, 0), do: 0.0
  defp calculate_change_percent(current, previous) do
    Float.round((current - previous) / previous * 100, 1)
  end

  defp determine_trend(change_percent) when change_percent > 0, do: :up
  defp determine_trend(change_percent) when change_percent < 0, do: :down
  defp determine_trend(_), do: :neutral

  defp calculate_fees(amount) when amount <= 0, do: 0
  defp calculate_fees(amount) do
    trunc(amount * @fee_percentage / 100)
  end

  defp calculate_next_settlement_date(today) do
    # Settlements happen weekly on Fridays
    days_until_friday = rem(5 - Date.day_of_week(today) + 7, 7)
    days_until_friday = if days_until_friday == 0, do: 7, else: days_until_friday
    Date.add(today, days_until_friday)
  end

  defp count_old_pending_payments(merchant_id) do
    one_hour_ago = DateTime.add(DateTime.utc_now(), -3600, :second)

    query =
      from(p in MerchantPayment,
        where: p.merchant_id == ^merchant_id,
        where: p.status == :pending,
        where: p.inserted_at < ^one_hour_ago,
        select: count(p.id)
      )

    Repo.one(query) || 0
  end

  defp count_recent_failed_payments(merchant_id) do
    today_start = DateTime.new!(Date.utc_today(), ~T[00:00:00], "Etc/UTC")

    query =
      from(p in MerchantPayment,
        where: p.merchant_id == ^merchant_id,
        where: p.status == :failed,
        where: p.inserted_at >= ^today_start,
        select: count(p.id)
      )

    Repo.one(query) || 0
  end

  defp count_new_customers(merchant_id, start_date, end_date) do
    # Customers whose first transaction is within this period
    subquery =
      from(p in MerchantPayment,
        where: p.merchant_id == ^merchant_id,
        where: p.status == :completed,
        group_by: p.customer_phone,
        select: %{
          phone: p.customer_phone,
          first_transaction: min(p.inserted_at)
        }
      )

    query =
      from(s in subquery(subquery),
        where: s.first_transaction >= ^start_date,
        where: s.first_transaction <= ^end_date,
        select: count(s.phone)
      )

    Repo.one(query) || 0
  end

  defp get_top_customers(merchant_id, start_date, end_date, limit) do
    query =
      from(p in MerchantPayment,
        where: p.merchant_id == ^merchant_id,
        where: p.status == :completed,
        where: p.inserted_at >= ^start_date,
        where: p.inserted_at <= ^end_date,
        group_by: p.customer_phone,
        order_by: [desc: sum(p.amount)],
        limit: ^limit,
        select: %{
          phone: p.customer_phone,
          total: sum(p.amount),
          count: count(p.id)
        }
      )

    Repo.all(query)
  end
end
