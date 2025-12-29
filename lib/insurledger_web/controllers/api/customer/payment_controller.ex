defmodule InsurLedgerWeb.Api.Customer.PaymentController do
  @moduledoc """
  Handles customer payment operations.

  Supports the full payment flow:
  1. Initiate - Create a PaymentIntent from QR scan data
  2. Confirm - Execute payment with PIN verification
  3. List - View payment history

  All endpoints require customer authentication.
  """

  use InsurLedgerWeb, :controller

  alias InsurLedger.CustomerPayments

  action_fallback InsurLedgerWeb.FallbackController

  @doc """
  Initiates a payment from a QR code scan.

  For static QR codes, amount must be provided.
  For dynamic QR codes, amount is taken from the payload.

  ## Request
      POST /api/customer/payments
      {
        "qr_payload": "SHIKA.1.S.terminal_id.merchant_code.signature.timestamp",
        "amount": 5000  // Required for static QR, optional for dynamic
      }

  ## Response (201)
      {
        "success": true,
        "data": {
          "payment_id": "uuid",
          "status": "pending_confirmation",
          "amount": 5000,
          "formatted_amount": "GHS 50.00",
          "fee": 50,
          "formatted_fee": "GHS 0.50",
          "total": 5050,
          "formatted_total": "GHS 50.50",
          "reference": "PAY-1234567890-123456",
          "merchant": { "id": "...", "name": "..." },
          "expires_at": "2024-01-01T12:05:00Z"
        }
      }
  """
  def create(conn, params) do
    customer_id = conn.assigns.current_user.id
    qr_payload = params["qr_payload"]
    amount = params["amount"]

    case CustomerPayments.initiate_payment(customer_id, qr_payload, amount) do
      {:ok, payment_intent} ->
        conn
        |> put_status(:created)
        |> json(%{success: true, data: payment_intent})

      {:error, :invalid_qr} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{
          success: false,
          error: %{
            code: "invalid_qr",
            message: "The QR code is invalid or malformed"
          }
        })

      {:error, :expired_qr} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{
          success: false,
          error: %{
            code: "expired_qr",
            message: "The QR code has expired"
          }
        })

      {:error, :merchant_not_found} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{
          success: false,
          error: %{
            code: "merchant_not_found",
            message: "The merchant could not be found"
          }
        })

      {:error, :merchant_not_verified} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{
          success: false,
          error: %{
            code: "merchant_not_verified",
            message: "The merchant is not verified to accept payments"
          }
        })

      {:error, :amount_required} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{
          success: false,
          error: %{
            code: "amount_required",
            message: "Amount is required for static QR codes"
          }
        })

      {:error, :invalid_amount} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{
          success: false,
          error: %{
            code: "invalid_amount",
            message: "The payment amount is invalid"
          }
        })

      {:error, :insufficient_balance} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{
          success: false,
          error: %{
            code: "insufficient_balance",
            message: "Insufficient balance to complete this payment"
          }
        })

      {:error, reason} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{
          success: false,
          error: %{
            code: to_string(reason),
            message: "Failed to initiate payment"
          }
        })
    end
  end

  @doc """
  Confirms a pending payment with the customer's PIN.

  ## Request
      POST /api/customer/payments/:id/confirm
      {
        "pin": "1234"
      }

  ## Response (200)
      {
        "success": true,
        "data": {
          "payment_id": "uuid",
          "status": "completed",
          "reference": "PAY-1234567890-123456",
          "amount": 5000,
          "formatted_amount": "GHS 50.00",
          "fee": 50,
          "total": 5050,
          "completed_at": "2024-01-01T12:01:30Z"
        }
      }
  """
  def confirm(conn, %{"id" => payment_id, "pin" => pin}) do
    customer_id = conn.assigns.current_user.id

    case CustomerPayments.confirm_payment(payment_id, customer_id, pin) do
      {:ok, completed_payment} ->
        conn
        |> put_status(:ok)
        |> json(%{success: true, data: completed_payment})

      {:error, :not_found} ->
        conn
        |> put_status(:not_found)
        |> json(%{
          success: false,
          error: %{
            code: "not_found",
            message: "Payment not found"
          }
        })

      {:error, :invalid_pin} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{
          success: false,
          error: %{
            code: "invalid_pin",
            message: "The PIN entered is incorrect"
          }
        })

      {:error, :expired} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{
          success: false,
          error: %{
            code: "expired",
            message: "This payment has expired. Please scan the QR code again."
          }
        })

      {:error, :already_completed} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{
          success: false,
          error: %{
            code: "already_completed",
            message: "This payment has already been completed"
          }
        })

      {:error, :insufficient_balance} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{
          success: false,
          error: %{
            code: "insufficient_balance",
            message: "Insufficient balance to complete this payment"
          }
        })

      {:error, reason} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{
          success: false,
          error: %{
            code: to_string(reason),
            message: "Failed to confirm payment"
          }
        })
    end
  end

  def confirm(conn, %{"id" => _payment_id}) do
    conn
    |> put_status(:unprocessable_entity)
    |> json(%{
      success: false,
      error: %{
        code: "pin_required",
        message: "PIN is required to confirm payment"
      }
    })
  end

  @doc """
  Lists payment history for the authenticated customer.

  ## Request
      GET /api/customer/payments
      GET /api/customer/payments?status=completed&limit=20&offset=0

  ## Response (200)
      {
        "success": true,
        "data": {
          "payments": [...],
          "pagination": {
            "limit": 20,
            "offset": 0,
            "total": 42,
            "has_more": true
          }
        }
      }
  """
  def index(conn, params) do
    customer_id = conn.assigns.current_user.id

    opts =
      []
      |> maybe_add_status(params["status"])
      |> maybe_add_limit(params["limit"])
      |> maybe_add_offset(params["offset"])

    payments = CustomerPayments.list_payments(customer_id, opts)
    total = CustomerPayments.count_payments(customer_id, opts)

    limit = Keyword.get(opts, :limit, 50)
    offset = Keyword.get(opts, :offset, 0)

    conn
    |> put_status(:ok)
    |> json(%{
      success: true,
      data: %{
        payments: payments,
        pagination: %{
          limit: limit,
          offset: offset,
          total: total,
          has_more: offset + length(payments) < total
        }
      }
    })
  end

  # ===========================================
  # Private Helpers
  # ===========================================

  defp maybe_add_status(opts, nil), do: opts
  defp maybe_add_status(opts, status) when status in ~w(pending completed expired failed) do
    Keyword.put(opts, :status, String.to_existing_atom(status))
  end
  defp maybe_add_status(opts, _), do: opts

  defp maybe_add_limit(opts, nil), do: opts
  defp maybe_add_limit(opts, limit) when is_binary(limit) do
    case Integer.parse(limit) do
      {n, ""} when n > 0 and n <= 100 -> Keyword.put(opts, :limit, n)
      _ -> opts
    end
  end
  defp maybe_add_limit(opts, limit) when is_integer(limit) and limit > 0 and limit <= 100 do
    Keyword.put(opts, :limit, limit)
  end
  defp maybe_add_limit(opts, _), do: opts

  defp maybe_add_offset(opts, nil), do: opts
  defp maybe_add_offset(opts, offset) when is_binary(offset) do
    case Integer.parse(offset) do
      {n, ""} when n >= 0 -> Keyword.put(opts, :offset, n)
      _ -> opts
    end
  end
  defp maybe_add_offset(opts, offset) when is_integer(offset) and offset >= 0 do
    Keyword.put(opts, :offset, offset)
  end
  defp maybe_add_offset(opts, _), do: opts
end
