defmodule InsurLedger.Insurance.PolicyPayments do
  @moduledoc """
  The PolicyPayments context manages payment processing for insurance policies.

  This module handles:
  - Payment initialization with Paystack
  - Split payment configuration for commission distribution
  - Payment lifecycle management (pending → success/failed)
  - Webhook processing for payment status updates
  - Payment queries and reporting

  Payment flow:
  1. Agent creates policy, moves to pending_payment status
  2. `initialize_payment/2` creates payment with split config
  3. Paystack returns authorization URL for customer
  4. Customer completes payment
  5. Webhook triggers `process_payment_success/2` or `process_payment_failure/3`
  6. Commissions are distributed based on split config
  """

  import Ecto.Query
  alias InsurLedger.Repo
  alias InsurLedger.Insurance.Policy
  alias InsurLedger.Insurance.PolicyPayment

  require Logger

  # Platform fee percentage (configurable in config)
  @platform_fee_percentage Application.compile_env(:insurledger, :platform_fee_percentage, Decimal.new("2.0"))

  # ============================================================================
  # Payment Initialization
  # ============================================================================

  @doc """
  Initializes a payment for a policy.

  Creates a payment record with calculated split configuration for
  automatic commission distribution via Paystack subaccounts.

  ## Parameters
  - policy: The policy to create payment for (must be preloaded with agent, broker)
  - opts: Optional parameters
    - :customer_email - Customer email (defaults to policy customer_email)
    - :customer_phone - Customer phone (defaults to policy customer_phone)
    - :customer_name - Customer name (defaults to policy customer_name)
    - :expires_in - Payment expiry in seconds (default: 24 hours)
    - :idempotency_key - Optional idempotency key for safe retries

  ## Returns
  - {:ok, payment} on success
  - {:error, changeset} on validation failure
  - {:error, reason} on other errors
  """
  def initialize_payment(%Policy{} = policy, opts \\ []) do
    policy = Repo.preload(policy, [:agent, :broker])

    with :ok <- validate_policy_for_payment(policy) do
      split_config = calculate_split_config(policy)

      expires_in = Keyword.get(opts, :expires_in, 86_400) # 24 hours
      expires_at = DateTime.utc_now()
        |> DateTime.add(expires_in, :second)
        |> DateTime.truncate(:second)

      attrs = %{
        policy_id: policy.id,
        amount: policy.premium_amount,
        currency: policy.currency,
        paystack_reference: generate_paystack_reference(),
        split_config: split_config,
        agent_commission_amount: split_config["agent"]["amount"],
        broker_commission_amount: split_config["broker"]["amount"],
        platform_fee_amount: split_config["platform"]["amount"],
        insurer_amount: split_config["insurer"]["amount"],
        customer_email: Keyword.get(opts, :customer_email, policy.customer_email),
        customer_phone: Keyword.get(opts, :customer_phone, policy.customer_phone),
        customer_name: Keyword.get(opts, :customer_name, policy.customer_name),
        expires_at: expires_at,
        idempotency_key: Keyword.get(opts, :idempotency_key),
        metadata: %{
          "policy_type" => to_string(policy.policy_type),
          "policy_reference" => policy.internal_reference
        }
      }

      %PolicyPayment{}
      |> PolicyPayment.create_changeset(attrs)
      |> Repo.insert()
    end
  end

  @doc """
  Creates a payment directly from attributes.

  This is primarily for testing and administrative purposes.
  For normal payment flow, use `initialize_payment/2` instead.

  ## Parameters
  - attrs: Map containing payment attributes

  ## Required attributes
  - :policy_id - The policy ID
  - :amount - Payment amount in smallest currency unit
  - :currency - Currency code (e.g., "GHS", "NGN")
  - :paystack_reference - Unique payment reference
  - :split_config - Commission split configuration
  - :agent_commission_amount - Agent commission amount
  - :broker_commission_amount - Broker commission amount
  - :platform_fee_amount - Platform fee amount
  - :insurer_amount - Insurer amount

  ## Returns
  - {:ok, payment} on success
  - {:error, changeset} on validation failure
  """
  def create_payment(attrs) when is_map(attrs) do
    %PolicyPayment{}
    |> PolicyPayment.create_changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Gets a payment by ID, wrapped in tuple.

  ## Returns
  - {:ok, payment} if found
  - {:error, :not_found} if not found
  """
  def get_payment(id) when is_binary(id) do
    case Repo.get(PolicyPayment, id) do
      nil -> {:error, :not_found}
      payment -> {:ok, payment}
    end
  end

  @doc """
  Updates payment with Paystack initialization response.

  Called after receiving response from Paystack initialize transaction API.

  ## Parameters
  - payment: The payment to update
  - paystack_response: Response from Paystack API containing access_code and authorization_url

  ## Returns
  - {:ok, payment} on success
  - {:error, changeset} on failure
  """
  def update_paystack_init(%PolicyPayment{} = payment, paystack_response) do
    attrs = %{
      paystack_access_code: paystack_response["access_code"],
      paystack_authorization_url: paystack_response["authorization_url"],
      paystack_response: paystack_response
    }

    payment
    |> PolicyPayment.paystack_init_changeset(attrs)
    |> Repo.update()
  end

  # ============================================================================
  # Payment Status Management
  # ============================================================================

  @doc """
  Marks a payment as processing.

  Called when we receive indication that payment is being processed.

  ## Returns
  - {:ok, payment} on success
  - {:error, changeset} on failure
  """
  def mark_processing(%PolicyPayment{} = payment) do
    payment
    |> PolicyPayment.processing_changeset()
    |> Repo.update()
  end

  @doc """
  Processes a successful payment.

  Called from Paystack webhook when payment is confirmed successful.
  Updates payment status and triggers commission distribution.

  ## Parameters
  - payment: The payment to update
  - paystack_data: Data from Paystack webhook

  ## Returns
  - {:ok, payment} on success
  - {:error, changeset} on failure
  """
  def process_payment_success(%PolicyPayment{} = payment, paystack_data) do
    attrs = %{
      paystack_transaction_id: paystack_data[:id] |> to_string(),
      paystack_response: paystack_data,
      payment_method: parse_payment_method(paystack_data)
    }

    payment
    |> PolicyPayment.success_changeset(attrs)
    |> Repo.update()
    |> case do
      {:ok, payment} ->
        # Trigger post-payment processing asynchronously
        # This would typically be handled by a background job
        Logger.info("Payment #{payment.id} successful, triggering commission distribution")
        {:ok, payment}

      error ->
        error
    end
  end

  @doc """
  Processes a failed payment.

  Called from Paystack webhook when payment fails.

  ## Parameters
  - payment: The payment to update
  - reason: Failure reason
  - paystack_data: Data from Paystack webhook

  ## Returns
  - {:ok, payment} on success
  - {:error, changeset} on failure
  """
  def process_payment_failure(%PolicyPayment{} = payment, reason, paystack_data \\ %{}) do
    payment
    |> PolicyPayment.failed_changeset(reason, paystack_data)
    |> Repo.update()
  end

  @doc """
  Marks a pending payment as expired.

  ## Returns
  - {:ok, payment} on success
  - {:error, changeset} on failure
  """
  def expire_payment(%PolicyPayment{} = payment) do
    payment
    |> PolicyPayment.expired_changeset()
    |> Repo.update()
  end

  @doc """
  Processes a refund for a successful payment.

  ## Parameters
  - payment: The payment to refund
  - reason: Reason for refund
  - refund_data: Data from Paystack refund response

  ## Returns
  - {:ok, payment} on success
  - {:error, changeset} on failure
  """
  def process_refund(%PolicyPayment{} = payment, reason, refund_data \\ %{}) do
    payment
    |> PolicyPayment.refund_changeset(reason, refund_data)
    |> Repo.update()
  end

  # ============================================================================
  # Payment Queries
  # ============================================================================

  @doc """
  Gets a payment by ID.

  Raises Ecto.NoResultsError if not found.
  """
  def get_payment!(id) do
    Repo.get!(PolicyPayment, id)
  end

  # Terminal payment states that should not be reprocessed
  @terminal_states [:success, :failed, :refunded]

  @doc """
  Gets a payment by Paystack reference.

  This function checks for idempotency - if the payment is already in a terminal
  state (success, failed, or refunded), it returns :already_processed to prevent
  duplicate processing from webhook retries.

  ## Returns
  - {:ok, payment} if found and pending/processing
  - {:error, :not_found} if not found
  - {:error, :already_processed} if payment is in a terminal state
  """
  def get_payment_by_reference(reference) do
    case Repo.get_by(PolicyPayment, paystack_reference: reference) do
      nil ->
        {:error, :not_found}

      %PolicyPayment{status: status} = _payment when status in @terminal_states ->
        {:error, :already_processed}

      payment ->
        {:ok, payment}
    end
  end

  @doc """
  Gets a payment by Paystack transaction ID.

  ## Returns
  - {:ok, payment} if found
  - {:error, :not_found} if not found
  """
  def get_payment_by_transaction_id(transaction_id) do
    case Repo.get_by(PolicyPayment, paystack_transaction_id: transaction_id) do
      nil -> {:error, :not_found}
      payment -> {:ok, payment}
    end
  end

  @doc """
  Gets a payment by idempotency key.

  ## Returns
  - {:ok, payment} if found
  - {:error, :not_found} if not found
  """
  def get_payment_by_idempotency_key(key) when is_binary(key) do
    case Repo.get_by(PolicyPayment, idempotency_key: key) do
      nil -> {:error, :not_found}
      payment -> {:ok, payment}
    end
  end

  @doc """
  Lists all payments for a policy.

  ## Options
  - :limit - Maximum number of payments to return (default: 100)
  - :offset - Number of records to skip (default: 0)
  - :status - Filter by status
  """
  def list_payments_for_policy(policy_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 100)
    offset = Keyword.get(opts, :offset, 0)
    status = Keyword.get(opts, :status)

    query =
      from p in PolicyPayment,
        where: p.policy_id == ^policy_id,
        order_by: [desc: p.inserted_at],
        limit: ^limit,
        offset: ^offset

    query =
      if status do
        where(query, [p], p.status == ^status)
      else
        query
      end

    Repo.all(query)
  end

  @doc """
  Gets the successful payment for a policy.

  ## Returns
  - {:ok, payment} if found
  - {:error, :not_found} if no successful payment exists
  """
  def get_successful_payment_for_policy(policy_id) do
    query =
      from p in PolicyPayment,
        where: p.policy_id == ^policy_id,
        where: p.status == :success,
        order_by: [desc: p.paid_at],
        limit: 1

    case Repo.one(query) do
      nil -> {:error, :not_found}
      payment -> {:ok, payment}
    end
  end

  @doc """
  Lists pending payments that have expired.

  Used by background job to expire stale payments.

  ## Options
  - :limit - Maximum number of payments to return (default: 100)
  """
  def list_expired_pending_payments(opts \\ []) do
    limit = Keyword.get(opts, :limit, 100)
    now = DateTime.utc_now()

    from(p in PolicyPayment,
      where: p.status == :pending,
      where: p.expires_at < ^now,
      order_by: [asc: p.expires_at],
      limit: ^limit
    )
    |> Repo.all()
  end

  @doc """
  Lists payments within a date range.

  ## Parameters
  - start_date: Start of date range
  - end_date: End of date range

  ## Options
  - :status - Filter by status
  - :currency - Filter by currency
  - :limit - Maximum number of payments to return (default: 1000)
  - :offset - Number of records to skip (default: 0)
  """
  def list_payments_by_date_range(start_date, end_date, opts \\ []) do
    limit = Keyword.get(opts, :limit, 1000)
    offset = Keyword.get(opts, :offset, 0)
    status = Keyword.get(opts, :status)
    currency = Keyword.get(opts, :currency)

    query =
      from p in PolicyPayment,
        where: p.initiated_at >= ^start_date,
        where: p.initiated_at <= ^end_date,
        order_by: [desc: p.initiated_at],
        limit: ^limit,
        offset: ^offset

    query =
      if status do
        where(query, [p], p.status == ^status)
      else
        query
      end

    query =
      if currency do
        where(query, [p], p.currency == ^currency)
      else
        query
      end

    Repo.all(query)
  end

  # ============================================================================
  # Statistics & Reporting
  # ============================================================================

  @doc """
  Gets payment statistics for a date range.

  ## Parameters
  - start_date: Start of date range
  - end_date: End of date range

  ## Options
  - :currency - Filter by currency

  ## Returns
  A map containing:
  - :total_count - Total number of payments
  - :successful_count - Number of successful payments
  - :failed_count - Number of failed payments
  - :total_amount - Total amount of successful payments
  - :total_commissions - Total commission amounts
  """
  def get_payment_stats(start_date, end_date, opts \\ []) do
    currency = Keyword.get(opts, :currency)

    base_query =
      from p in PolicyPayment,
        where: p.initiated_at >= ^start_date,
        where: p.initiated_at <= ^end_date

    base_query =
      if currency do
        where(base_query, [p], p.currency == ^currency)
      else
        base_query
      end

    total_count = Repo.aggregate(base_query, :count)

    success_query = where(base_query, [p], p.status == :success)
    successful_count = Repo.aggregate(success_query, :count)

    failed_query = where(base_query, [p], p.status == :failed)
    failed_count = Repo.aggregate(failed_query, :count)

    total_amount = Repo.aggregate(success_query, :sum, :amount) || 0

    total_agent_commission = Repo.aggregate(success_query, :sum, :agent_commission_amount) || 0
    total_broker_commission = Repo.aggregate(success_query, :sum, :broker_commission_amount) || 0
    total_platform_fees = Repo.aggregate(success_query, :sum, :platform_fee_amount) || 0

    %{
      total_count: total_count,
      successful_count: successful_count,
      failed_count: failed_count,
      pending_count: total_count - successful_count - failed_count,
      success_rate: if(total_count > 0, do: successful_count / total_count * 100, else: 0),
      total_amount: total_amount,
      total_commissions: %{
        agent: total_agent_commission,
        broker: total_broker_commission,
        platform: total_platform_fees
      }
    }
  end

  @doc """
  Gets payment totals grouped by currency.

  ## Parameters
  - start_date: Start of date range
  - end_date: End of date range

  ## Returns
  A map with currency codes as keys and total amounts as values.
  """
  def get_payment_totals_by_currency(start_date, end_date) do
    from(p in PolicyPayment,
      where: p.initiated_at >= ^start_date,
      where: p.initiated_at <= ^end_date,
      where: p.status == :success,
      group_by: p.currency,
      select: {p.currency, sum(p.amount)}
    )
    |> Repo.all()
    |> Map.new()
  end

  @doc """
  Gets payment method distribution for successful payments.

  ## Parameters
  - start_date: Start of date range
  - end_date: End of date range

  ## Returns
  A map with payment methods as keys and counts as values.
  """
  def get_payment_method_distribution(start_date, end_date) do
    from(p in PolicyPayment,
      where: p.initiated_at >= ^start_date,
      where: p.initiated_at <= ^end_date,
      where: p.status == :success,
      where: not is_nil(p.payment_method),
      group_by: p.payment_method,
      select: {p.payment_method, count(p.id)}
    )
    |> Repo.all()
    |> Map.new()
  end

  # ============================================================================
  # Query Helpers
  # ============================================================================

  @doc """
  Gets a payment with preloaded associations.

  ## Options
  - :preload - List of associations to preload (default: [])

  ## Examples

      get_payment_with_preloads(payment_id, preload: [:policy])
  """
  def get_payment_with_preloads(id, opts \\ []) do
    preloads = Keyword.get(opts, :preload, [])

    PolicyPayment
    |> Repo.get(id)
    |> case do
      nil -> nil
      payment -> Repo.preload(payment, preloads)
    end
  end

  # ============================================================================
  # Private Helpers
  # ============================================================================

  defp validate_policy_for_payment(policy) do
    cond do
      policy.status not in [:draft, :pending_payment] ->
        {:error, :invalid_policy_status}

      is_nil(policy.premium_amount) or policy.premium_amount <= 0 ->
        {:error, :invalid_premium_amount}

      is_nil(policy.agent) ->
        {:error, :agent_not_loaded}

      is_nil(policy.broker) ->
        {:error, :broker_not_loaded}

      true ->
        :ok
    end
  end

  defp calculate_split_config(policy) do
    premium = policy.premium_amount
    agent_rate = Decimal.to_float(policy.agent_commission_rate) / 100
    broker_rate = Decimal.to_float(policy.broker_commission_rate) / 100
    platform_rate = Decimal.to_float(@platform_fee_percentage) / 100

    # Calculate commission amounts
    agent_amount = round(premium * agent_rate)
    broker_amount = round(premium * broker_rate)
    platform_amount = round(premium * platform_rate)
    insurer_amount = premium - agent_amount - broker_amount - platform_amount

    # Ensure insurer gets any rounding remainder
    if insurer_amount < 0 do
      raise "Invalid commission configuration: commissions exceed premium"
    end

    %{
      "agent" => %{
        "amount" => agent_amount,
        "subaccount" => policy.agent.paystack_subaccount_code
      },
      "broker" => %{
        "amount" => broker_amount,
        "subaccount" => policy.broker && policy.broker.paystack_subaccount_code
      },
      "platform" => %{
        "amount" => platform_amount
      },
      "insurer" => %{
        "amount" => insurer_amount
      }
    }
  end

  defp generate_paystack_reference do
    # Generate unique reference: INSUR-YYYYMMDDHHMMSS-RANDOM
    timestamp = DateTime.utc_now()
      |> Calendar.strftime("%Y%m%d%H%M%S")
    random = :crypto.strong_rand_bytes(4) |> Base.encode16()
    "INSUR-#{timestamp}-#{random}"
  end

  defp parse_payment_method(paystack_data) do
    channel = paystack_data[:channel]

    case channel do
      "card" -> :card
      "mobile_money" -> :mobile_money
      "bank_transfer" -> :bank_transfer
      "ussd" -> :ussd
      "qr" -> :qr
      _ -> nil
    end
  end
end
