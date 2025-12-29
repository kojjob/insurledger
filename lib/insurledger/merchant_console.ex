defmodule InsurLedger.MerchantConsole do
  @moduledoc """
  The MerchantConsole context provides real-time payment tracking for merchants.

  This context enables:
  - Recording payments with real-time PubSub broadcasts
  - Querying recent payments for display
  - Computing daily statistics
  - Checking settlement account balances
  - Advanced analytics with period-based filtering
  - Customer insights and action items

  ## Real-time Updates

  When a payment is recorded, it broadcasts to the merchant's channel:

      Phoenix.PubSub.subscribe(InsurLedger.PubSub, "merchant:\#{merchant_id}:payments")

  Subscribers receive `{:new_payment, payment}` messages.

  ## Analytics

  The analytics functions support period-based filtering:
  - `:today` - Current day
  - `:week` - Last 7 days
  - `:month` - Last 30 days
  - `{:custom, start_date, end_date}` - Custom date range
  """

  import Ecto.Query, warn: false
  alias InsurLedger.Repo
  alias InsurLedger.MerchantConsole.{MerchantPayment, Analytics}
  alias InsurLedger.Merchants
  alias InsurLedger.Webhooks

  require Logger

  @pubsub InsurLedger.PubSub

  # ============================================================================
  # Payment Recording
  # ============================================================================

  @doc """
  Records a new merchant payment and broadcasts to subscribers.

  ## Parameters

  - attrs: Map containing:
    - merchant_id: The merchant receiving the payment
    - terminal_id: (optional) The terminal that processed the payment
    - customer_phone: The customer's phone number
    - amount: Amount in pesewas (must be positive)
    - currency: Currency code (default: "GHS")
    - reference: Unique payment reference
    - status: Payment status (:pending, :completed, :failed)

  ## Returns

  - `{:ok, payment}` - Payment recorded successfully
  - `{:error, changeset}` - Validation failed

  ## Examples

      iex> record_payment(%{
      ...>   merchant_id: "uuid",
      ...>   customer_phone: "+233244123456",
      ...>   amount: 100_00,
      ...>   currency: "GHS",
      ...>   reference: "PAY123",
      ...>   status: :completed
      ...> })
      {:ok, %MerchantPayment{}}
  """
  def record_payment(attrs) do
    %MerchantPayment{}
    |> MerchantPayment.changeset(attrs)
    |> Repo.insert()
    |> case do
      {:ok, payment} ->
        broadcast_payment(payment)
        dispatch_payment_webhook(payment, "payment.completed")
        {:ok, payment}

      error ->
        error
    end
  end

  defp broadcast_payment(payment) do
    Phoenix.PubSub.broadcast(
      @pubsub,
      "merchant:#{payment.merchant_id}:payments",
      {:new_payment, payment}
    )
  end

  # ============================================================================
  # Payment Queries
  # ============================================================================

  @doc """
  Lists recent payments for a merchant.

  ## Options

  - `:limit` - Maximum number of payments to return (default: 50)
  - `:offset` - Number of payments to skip (default: 0)
  - `:status` - Filter by status (optional)
  - `:search` - Search by reference or phone number (optional)

  ## Examples

      iex> list_recent_payments(merchant_id, limit: 10)
      [%MerchantPayment{}, ...]

      iex> list_recent_payments(merchant_id, search: "PAY123")
      [%MerchantPayment{reference: "PAY123"}]
  """
  def list_recent_payments(merchant_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 50)
    offset = Keyword.get(opts, :offset, 0)
    status = Keyword.get(opts, :status)
    search = Keyword.get(opts, :search)

    query =
      from(p in MerchantPayment,
        where: p.merchant_id == ^merchant_id,
        order_by: [desc: p.inserted_at],
        limit: ^limit,
        offset: ^offset
      )

    query =
      if status do
        where(query, [p], p.status == ^status)
      else
        query
      end

    query =
      if search && search != "" do
        search_term = "%#{search}%"
        where(query, [p], ilike(p.reference, ^search_term) or ilike(p.customer_phone, ^search_term))
      else
        query
      end

    Repo.all(query)
  end

  @doc """
  Counts payments for a merchant with optional filters.

  ## Options

  - `:status` - Filter by status (optional)
  - `:search` - Search by reference or phone number (optional)

  ## Examples

      iex> count_payments(merchant_id)
      42

      iex> count_payments(merchant_id, status: :completed)
      30

      iex> count_payments(merchant_id, search: "PAY")
      5
  """
  def count_payments(merchant_id, opts \\ []) do
    status = Keyword.get(opts, :status)
    search = Keyword.get(opts, :search)

    query =
      from(p in MerchantPayment,
        where: p.merchant_id == ^merchant_id,
        select: count(p.id)
      )

    query =
      if status do
        where(query, [p], p.status == ^status)
      else
        query
      end

    query =
      if search && search != "" do
        search_term = "%#{search}%"
        where(query, [p], ilike(p.reference, ^search_term) or ilike(p.customer_phone, ^search_term))
      else
        query
      end

    Repo.one(query) || 0
  end

  @doc """
  Gets a specific payment by ID.

  ## Returns

  - `{:ok, payment}` - Payment found
  - `{:error, :not_found}` - Payment not found
  """
  def get_payment(id) do
    case Repo.get(MerchantPayment, id) do
      nil -> {:error, :not_found}
      payment -> {:ok, payment}
    end
  end

  @doc """
  Gets a payment by reference.

  ## Returns

  - `{:ok, payment}` - Payment found
  - `{:error, :not_found}` - Payment not found
  """
  def get_payment_by_reference(reference) do
    case Repo.get_by(MerchantPayment, reference: reference) do
      nil -> {:error, :not_found}
      payment -> {:ok, payment}
    end
  end

  # ============================================================================
  # Statistics
  # ============================================================================

  @doc """
  Gets payment statistics for a merchant for today.

  ## Returns

  A map containing:
  - `total_today`: Total amount received today (in pesewas)
  - `transaction_count_today`: Number of transactions today
  - `average_transaction`: Average transaction amount

  ## Examples

      iex> get_merchant_stats(merchant_id)
      %{
        total_today: 150000,
        transaction_count_today: 15,
        average_transaction: 10000
      }
  """
  def get_merchant_stats(merchant_id) do
    today_start = Date.utc_today() |> DateTime.new!(~T[00:00:00], "Etc/UTC")

    query =
      from(p in MerchantPayment,
        where: p.merchant_id == ^merchant_id,
        where: p.status == :completed,
        where: p.inserted_at >= ^today_start,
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
      total_today: result.total,
      transaction_count_today: result.count,
      average_transaction: average
    }
  end

  @doc """
  Gets the settlement account balance for a merchant.

  ## Returns

  - `{:ok, balance}` - Balance in pesewas
  - `{:error, :merchant_not_found}` - Merchant doesn't exist
  - `{:error, :no_settlement_account}` - Merchant has no settlement account

  ## Examples

      iex> get_merchant_balance(merchant_id)
      {:ok, 500_00}
  """
  def get_merchant_balance(merchant_id) do
    case Merchants.get_merchant(merchant_id) do
      nil ->
        {:error, :merchant_not_found}

      merchant ->
        merchant = Repo.preload(merchant, :settlement_account)

        case merchant.settlement_account do
          nil -> {:error, :no_settlement_account}
          account -> {:ok, account.balance}
        end
    end
  end

  # ============================================================================
  # Payment Status Updates
  # ============================================================================

  @doc """
  Marks a pending payment as completed.

  ## Returns

  - `{:ok, payment}` - Payment marked as completed
  - `{:error, changeset}` - Update failed
  """
  def complete_payment(%MerchantPayment{} = payment) do
    payment
    |> MerchantPayment.complete_changeset()
    |> Repo.update()
    |> case do
      {:ok, updated} ->
        broadcast_payment_update(updated)
        {:ok, updated}

      error ->
        error
    end
  end

  @doc """
  Marks a payment as failed with an error message.

  ## Parameters

  - payment: The payment to update
  - error_message: Description of why the payment failed

  ## Returns

  - `{:ok, payment}` - Payment marked as failed
  - `{:error, changeset}` - Update failed
  """
  def fail_payment(%MerchantPayment{} = payment, error_message) do
    payment
    |> MerchantPayment.fail_changeset(error_message)
    |> Repo.update()
    |> case do
      {:ok, updated} ->
        broadcast_payment_update(updated)
        dispatch_payment_webhook(updated, "payment.failed")
        {:ok, updated}

      error ->
        error
    end
  end

  @doc """
  Marks a payment as refunded.

  ## Returns

  - `{:ok, payment}` - Payment marked as refunded
  - `{:error, changeset}` - Update failed
  """
  def refund_payment(%MerchantPayment{} = payment) do
    payment
    |> MerchantPayment.refund_changeset()
    |> Repo.update()
    |> case do
      {:ok, updated} ->
        broadcast_payment_update(updated)
        dispatch_payment_webhook(updated, "payment.refunded")
        {:ok, updated}

      error ->
        error
    end
  end

  defp broadcast_payment_update(payment) do
    Phoenix.PubSub.broadcast(
      @pubsub,
      "merchant:#{payment.merchant_id}:payments",
      {:payment_updated, payment}
    )
  end

  # ============================================================================
  # Subscription Helpers
  # ============================================================================

  @doc """
  Subscribes to payment updates for a merchant.

  ## Events

  - `{:new_payment, payment}` - New payment received
  - `{:payment_updated, payment}` - Payment status changed
  """
  def subscribe(merchant_id) do
    Phoenix.PubSub.subscribe(@pubsub, "merchant:#{merchant_id}:payments")
  end

  @doc """
  Unsubscribes from payment updates for a merchant.
  """
  def unsubscribe(merchant_id) do
    Phoenix.PubSub.unsubscribe(@pubsub, "merchant:#{merchant_id}:payments")
  end

  # ============================================================================
  # Webhook Integration
  # ============================================================================

  defp dispatch_payment_webhook(payment, event_type) do
    payload = build_webhook_payload(payment, event_type)

    case Webhooks.dispatch_event(event_type, payment.merchant_id, payment.id, payload) do
      {:ok, count} when count > 0 ->
        Logger.info("[MerchantConsole] Dispatched #{event_type} webhook for payment #{payment.id} to #{count} endpoints")

      {:ok, 0} ->
        # No endpoints subscribed to this event, that's fine
        :ok
    end
  end

  defp build_webhook_payload(payment, event_type) do
    %{
      event: event_type,
      payment: %{
        id: payment.id,
        reference: payment.reference,
        amount: payment.amount,
        currency: payment.currency || "GHS",
        status: to_string(payment.status),
        customer_phone: mask_phone(payment.customer_phone),
        terminal_id: payment.terminal_id,
        created_at: payment.inserted_at,
        completed_at: payment.completed_at,
        failed_at: payment.failed_at,
        error_message: payment.error_message
      },
      merchant_id: payment.merchant_id,
      occurred_at: DateTime.utc_now() |> DateTime.to_iso8601()
    }
  end

  defp mask_phone(nil), do: nil
  defp mask_phone(phone) when byte_size(phone) < 8, do: "***"
  defp mask_phone(phone) do
    # Show last 4 digits: +233******1234
    prefix = String.slice(phone, 0, 4)
    suffix = String.slice(phone, -4, 4)
    "#{prefix}******#{suffix}"
  end

  # ============================================================================
  # Analytics Delegation
  # ============================================================================

  @doc """
  Gets payment statistics for a merchant for a specific period.

  See `InsurLedger.MerchantConsole.Analytics.get_stats_for_period/2` for full documentation.
  """
  defdelegate get_stats_for_period(merchant_id, period), to: Analytics

  @doc """
  Gets payment statistics with comparison to previous period.

  See `InsurLedger.MerchantConsole.Analytics.get_comparison_stats/2` for full documentation.
  """
  defdelegate get_comparison_stats(merchant_id, period), to: Analytics

  @doc """
  Gets daily revenue data for charting.

  See `InsurLedger.MerchantConsole.Analytics.get_daily_revenue/2` for full documentation.
  """
  def get_daily_revenue(merchant_id, opts \\ []) do
    Analytics.get_daily_revenue(merchant_id, opts)
  end

  @doc """
  Gets failed transaction statistics with reason breakdown.

  See `InsurLedger.MerchantConsole.Analytics.get_failed_transaction_stats/2` for full documentation.
  """
  defdelegate get_failed_transaction_stats(merchant_id, period), to: Analytics

  @doc """
  Gets fees breakdown for a merchant.

  See `InsurLedger.MerchantConsole.Analytics.get_fees_breakdown/2` for full documentation.
  """
  defdelegate get_fees_breakdown(merchant_id, period), to: Analytics

  @doc """
  Gets settlement information including next settlement date.

  See `InsurLedger.MerchantConsole.Analytics.get_settlement_info/1` for full documentation.
  """
  defdelegate get_settlement_info(merchant_id), to: Analytics

  @doc """
  Gets month-to-date statistics.

  See `InsurLedger.MerchantConsole.Analytics.get_mtd_stats/1` for full documentation.
  """
  defdelegate get_mtd_stats(merchant_id), to: Analytics

  @doc """
  Gets action items requiring merchant attention.

  See `InsurLedger.MerchantConsole.Analytics.get_action_items/1` for full documentation.
  """
  defdelegate get_action_items(merchant_id), to: Analytics

  @doc """
  Gets customer insights including unique customers and repeat rate.

  See `InsurLedger.MerchantConsole.Analytics.get_customer_insights/2` for full documentation.
  """
  defdelegate get_customer_insights(merchant_id, period), to: Analytics
end
