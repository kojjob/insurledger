defmodule InsurLedger.CustomerPayments do
  @moduledoc """
  Context for customer-initiated QR payments.

  Handles the customer payment flow:
  1. Scan QR → Validate and return merchant info
  2. Initiate payment → Create PaymentIntent with amount + fee calculation
  3. Confirm with PIN → Execute payment, update balances

  Payment intents expire after 5 minutes if not confirmed.
  """

  import Ecto.Query, warn: false
  alias InsurLedger.Repo
  alias InsurLedger.{QR, Ledger, Accounts, MerchantConsole, Risk, Audit}
  alias InsurLedger.CustomerPayments.PaymentIntent

  # Payment intent expires after 5 minutes
  @intent_expiry_seconds 300

  # ===========================================
  # QR Scanning
  # ===========================================

  @doc """
  Validates a QR payload and returns merchant/payment info.

  Returns structured data suitable for display to customer before payment.
  """
  def scan_qr(payload) when is_binary(payload) do
    case QR.validate_qr(payload) do
      {:ok, qr_data} ->
        format_scan_result(qr_data)

      {:error, :invalid_format} ->
        {:error, :invalid_qr}

      {:error, :invalid_payload} ->
        {:error, :invalid_qr}

      {:error, :invalid_signature} ->
        {:error, :invalid_qr}

      {:error, :qr_expired} ->
        {:error, :expired_qr}

      {:error, :expired} ->
        {:error, :expired_qr}

      {:error, :terminal_not_found} ->
        {:error, :merchant_not_found}

      {:error, :merchant_suspended} ->
        {:error, :merchant_suspended}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp format_scan_result(qr_data) do
    is_dynamic = qr_data.type == :dynamic
    # Convert Decimal amounts to integers for consistent API response
    raw_amount = if is_dynamic, do: qr_data.amount, else: nil
    amount = normalize_amount_for_display(raw_amount)

    result = %{
      type: qr_data.type,
      terminal_id: qr_data.terminal.id,
      merchant: %{
        id: qr_data.merchant.id,
        name: qr_data.merchant.business_name,
        verified: qr_data.merchant.verified_at != nil
      },
      terminal: %{
        id: qr_data.terminal.id,
        name: qr_data.terminal.name
      },
      location: %{
        name: qr_data.location.name,
        address: qr_data.location.address,
        city: qr_data.location.city
      },
      requires_amount: !is_dynamic,
      amount: amount,
      formatted_amount: if(amount, do: format_currency(amount), else: nil),
      reference: if(is_dynamic, do: qr_data[:reference], else: nil)
    }

    {:ok, result}
  end

  defp normalize_amount_for_display(nil), do: nil
  defp normalize_amount_for_display(%Decimal{} = amount), do: Decimal.to_integer(amount)
  defp normalize_amount_for_display(amount) when is_integer(amount), do: amount

  # ===========================================
  # Payment Initiation
  # ===========================================

  @doc """
  Initiates a payment from QR scan.

  For static QR, amount must be provided.
  For dynamic QR, amount is taken from the payload.

  Creates a PaymentIntent that must be confirmed with PIN within 5 minutes.
  """
  def initiate_payment(customer_id, qr_payload, amount \\ nil) do
    with {:ok, qr_data} <- QR.validate_qr(qr_payload),
         {:ok, validated_amount} <- validate_amount(qr_data, amount),
         :ok <- validate_merchant(qr_data.merchant),
         :ok <- validate_risk_limits(customer_id, validated_amount),
         :ok <- validate_customer_balance(customer_id, validated_amount),
         {:ok, fee} <- calculate_fee(validated_amount),
         {:ok, intent} <- create_payment_intent(customer_id, qr_data, validated_amount, fee) do
      # Log successful payment initiation
      Audit.log_success(:user, customer_id, "payment.initiated", "payment_intent", intent.id,
        metadata: %{
          amount: validated_amount,
          fee: fee,
          merchant_id: qr_data.merchant.id,
          qr_type: qr_data.type
        }
      )

      {:ok, format_intent(intent, qr_data)}
    else
      {:error, :daily_limit_exceeded} = error ->
        Audit.log_blocked(:user, customer_id, "payment.initiated", "payment_intent", nil,
          "Daily transaction limit exceeded"
        )
        error

      {:error, :velocity_limit_exceeded} = error ->
        Audit.log_blocked(:user, customer_id, "payment.initiated", "payment_intent", nil,
          "Transaction velocity limit exceeded"
        )
        error

      {:error, :user_blocked} = error ->
        Audit.log_blocked(:user, customer_id, "payment.initiated", "payment_intent", nil,
          "User is blocked from transactions"
        )
        error

      error ->
        error
    end
  end

  defp validate_amount(%{type: :static}, nil), do: {:error, :amount_required}
  defp validate_amount(%{type: :static}, amount) when is_integer(amount) and amount > 0, do: {:ok, amount}
  defp validate_amount(%{type: :dynamic, amount: %Decimal{} = amount}, _), do: {:ok, Decimal.to_integer(amount)}
  defp validate_amount(%{type: :dynamic, amount: amount}, _) when is_integer(amount), do: {:ok, amount}
  defp validate_amount(_, _), do: {:error, :invalid_amount}

  defp validate_merchant(%{verified_at: verified_at}) when not is_nil(verified_at), do: :ok
  defp validate_merchant(_), do: {:error, :merchant_not_verified}

  defp validate_risk_limits(customer_id, amount) do
    case Risk.assess_transaction(customer_id, amount, :merchant) do
      {:ok, :allowed} ->
        :ok

      {:error, :blocked, _reason} ->
        {:error, :user_blocked}

      {:error, :limit_exceeded, %{type: type}} when type in [:daily, :merchant_daily] ->
        {:error, :daily_limit_exceeded}

      {:error, :limit_exceeded, _details} ->
        {:error, :velocity_limit_exceeded}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp validate_customer_balance(customer_id, amount) do
    balance = Ledger.get_balance(customer_id)
    amount_int = normalize_amount(amount)
    fee = calculate_fee_amount(amount_int)
    total = amount_int + fee

    if balance >= total do
      :ok
    else
      {:error, :insufficient_balance}
    end
  end

  defp normalize_amount(%Decimal{} = amount), do: Decimal.to_integer(amount)
  defp normalize_amount(amount) when is_integer(amount), do: amount

  defp calculate_fee(amount) do
    {:ok, calculate_fee_amount(amount)}
  end

  defp calculate_fee_amount(amount) when is_integer(amount) do
    # 1% fee, minimum 10 pesewas, maximum 500 pesewas
    fee = round(amount * 0.01)
    fee |> max(10) |> min(500)
  end

  defp calculate_fee_amount(%Decimal{} = amount) do
    # Convert Decimal to integer (amount is in pesewas)
    amount_int = Decimal.to_integer(amount)
    calculate_fee_amount(amount_int)
  end

  defp create_payment_intent(customer_id, qr_data, amount, fee) do
    expires_at = DateTime.utc_now() |> DateTime.add(@intent_expiry_seconds, :second)

    attrs = %{
      customer_id: customer_id,
      merchant_id: qr_data.merchant.id,
      terminal_id: qr_data.terminal.id,
      location_id: qr_data.location.id,
      amount: amount,
      fee: fee,
      total: amount + fee,
      reference: generate_reference(),
      qr_type: qr_data.type,
      qr_reference: if(qr_data.type == :dynamic, do: qr_data.reference, else: nil),
      status: :pending,
      expires_at: expires_at
    }

    %PaymentIntent{}
    |> PaymentIntent.changeset(attrs)
    |> Repo.insert()
  end

  defp format_intent(intent, qr_data) do
    %{
      payment_id: intent.id,
      status: "pending_confirmation",
      amount: intent.amount,
      formatted_amount: format_currency(intent.amount),
      fee: intent.fee,
      formatted_fee: format_currency(intent.fee),
      total: intent.total,
      formatted_total: format_currency(intent.total),
      reference: intent.reference,
      merchant: %{
        id: qr_data.merchant.id,
        name: qr_data.merchant.business_name
      },
      expires_at: intent.expires_at
    }
  end

  # ===========================================
  # Payment Confirmation
  # ===========================================

  @doc """
  Confirms a payment intent with customer's PIN.

  Validates:
  - Intent exists and belongs to customer
  - Intent is not expired
  - Intent is still pending
  - PIN is correct
  - Customer has sufficient balance

  On success, executes the payment and credits merchant.
  """
  def confirm_payment(payment_id, customer_id, pin) do
    with {:ok, intent} <- get_intent(payment_id),
         :ok <- validate_intent_ownership(intent, customer_id),
         :ok <- validate_intent_status(intent),
         :ok <- validate_intent_expiry(intent),
         :ok <- verify_customer_pin(customer_id, pin),
         {:ok, completed_intent} <- execute_payment(intent) do
      # Record transaction for velocity tracking
      Risk.record_transaction(customer_id, intent.amount, type: :merchant)

      # Log successful payment completion
      Audit.log_success(:user, customer_id, "payment.completed", "payment_intent", intent.id,
        metadata: %{
          amount: intent.amount,
          fee: intent.fee,
          total: intent.total,
          merchant_id: intent.merchant_id,
          reference: intent.reference
        }
      )

      {:ok, format_completed_payment(completed_intent)}
    else
      {:error, :invalid_pin} = error ->
        Audit.log_failure(:user, customer_id, "payment.confirmed", "payment_intent", payment_id,
          "Invalid PIN provided"
        )
        error

      {:error, :insufficient_balance} = error ->
        Audit.log_failure(:user, customer_id, "payment.confirmed", "payment_intent", payment_id,
          "Insufficient balance"
        )
        error

      {:error, :expired} = error ->
        Audit.log_failure(:user, customer_id, "payment.confirmed", "payment_intent", payment_id,
          "Payment intent expired"
        )
        error

      error ->
        error
    end
  end

  defp get_intent(payment_id) do
    case Repo.get(PaymentIntent, payment_id) do
      nil -> {:error, :not_found}
      intent -> {:ok, intent}
    end
  end

  defp validate_intent_ownership(%{customer_id: customer_id}, customer_id), do: :ok
  defp validate_intent_ownership(_, _), do: {:error, :not_found}

  defp validate_intent_status(%{status: :pending}), do: :ok
  defp validate_intent_status(%{status: :completed}), do: {:error, :already_completed}
  defp validate_intent_status(%{status: :expired}), do: {:error, :expired}
  defp validate_intent_status(%{status: :failed}), do: {:error, :payment_failed}
  defp validate_intent_status(_), do: {:error, :invalid_status}

  defp validate_intent_expiry(%{expires_at: expires_at}) do
    if DateTime.compare(DateTime.utc_now(), expires_at) == :lt do
      :ok
    else
      {:error, :expired}
    end
  end

  defp verify_customer_pin(customer_id, pin) do
    case Accounts.get_user(customer_id) do
      nil -> {:error, :not_found}
      user ->
        if Accounts.verify_pin(user, pin) do
          :ok
        else
          {:error, :invalid_pin}
        end
    end
  end

  defp execute_payment(intent) do
    Repo.transaction(fn ->
      # Debit customer
      case Ledger.debit_account(intent.customer_id, intent.total, "Payment to merchant #{intent.merchant_id}") do
        {:ok, _entry} ->
          # Record merchant payment (this credits their settlement balance)
          case MerchantConsole.record_payment(%{
            merchant_id: intent.merchant_id,
            terminal_id: intent.terminal_id,
            amount: intent.amount,
            reference: intent.reference,
            customer_phone: get_customer_phone(intent.customer_id)
          }) do
            {:ok, _payment} ->
              # Update intent status
              {:ok, updated_intent} =
                intent
                |> PaymentIntent.complete_changeset()
                |> Repo.update()

              updated_intent

            {:error, reason} ->
              Repo.rollback(reason)
          end

        {:error, :insufficient_balance} ->
          Repo.rollback(:insufficient_balance)

        {:error, reason} ->
          Repo.rollback(reason)
      end
    end)
  end

  defp get_customer_phone(customer_id) do
    case Accounts.get_user(customer_id) do
      nil -> "Unknown"
      user -> user.phone
    end
  end

  defp format_completed_payment(intent) do
    %{
      payment_id: intent.id,
      status: "completed",
      reference: intent.reference,
      amount: intent.amount,
      formatted_amount: format_currency(intent.amount),
      fee: intent.fee,
      total: intent.total,
      completed_at: intent.completed_at
    }
  end

  # ===========================================
  # Payment History
  # ===========================================

  @doc """
  Lists payment intents for a customer.

  Options:
  - :status - filter by status (default: all)
  - :limit - max entries to return (default: 50)
  - :offset - entries to skip (default: 0)
  """
  def list_payments(customer_id, opts \\ []) do
    status = Keyword.get(opts, :status)
    limit = Keyword.get(opts, :limit, 50)
    offset = Keyword.get(opts, :offset, 0)

    query =
      PaymentIntent
      |> where(customer_id: ^customer_id)
      |> order_by(desc: :inserted_at)

    query =
      if status do
        where(query, status: ^status)
      else
        query
      end

    intents =
      query
      |> limit(^limit)
      |> offset(^offset)
      |> Repo.all()
      |> Repo.preload([:merchant, :terminal, :location])

    Enum.map(intents, &format_payment_history/1)
  end

  @doc """
  Counts payments for pagination.
  """
  def count_payments(customer_id, opts \\ []) do
    status = Keyword.get(opts, :status)

    query =
      PaymentIntent
      |> where(customer_id: ^customer_id)

    query =
      if status do
        where(query, status: ^status)
      else
        query
      end

    Repo.aggregate(query, :count)
  end

  defp format_payment_history(intent) do
    %{
      id: intent.id,
      status: to_string(intent.status),
      amount: intent.amount,
      formatted_amount: format_currency(intent.amount),
      fee: intent.fee,
      total: intent.total,
      reference: intent.reference,
      merchant: %{
        id: intent.merchant_id,
        name: intent.merchant && intent.merchant.business_name
      },
      created_at: intent.inserted_at,
      completed_at: intent.completed_at
    }
  end

  # ===========================================
  # Helpers
  # ===========================================

  defp format_currency(amount) when is_integer(amount) do
    cedis = amount / 100
    "GHS #{:erlang.float_to_binary(cedis, decimals: 2)}"
  end

  defp format_currency(_), do: "GHS 0.00"

  defp generate_reference do
    timestamp = DateTime.utc_now() |> DateTime.to_unix()
    random = :rand.uniform(999_999) |> Integer.to_string() |> String.pad_leading(6, "0")
    "PAY-#{timestamp}-#{random}"
  end
end
