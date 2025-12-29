defmodule InsurLedgerWeb.Api.Customer.QRController do
  @moduledoc """
  Handles QR code scanning for customer payments.

  Customers scan merchant QR codes to initiate payments.
  This controller validates the QR and returns merchant info.
  """

  use InsurLedgerWeb, :controller

  alias InsurLedger.CustomerPayments

  action_fallback InsurLedgerWeb.FallbackController

  @doc """
  Scans and validates a QR code payload.

  Returns merchant information and payment requirements.

  ## Request
      POST /api/customer/qr/scan
      {
        "payload": "SHIKA.1.S.terminal_id.merchant_code.signature.timestamp"
      }

  ## Response (200)
      {
        "success": true,
        "data": {
          "type": "static" | "dynamic",
          "merchant": { "id": "...", "name": "...", "verified": true },
          "terminal": { "id": "...", "name": "..." },
          "location": { "name": "...", "address": "...", "city": "..." },
          "requires_amount": true | false,
          "amount": null | 5000,
          "formatted_amount": null | "GHS 50.00"
        }
      }
  """
  def scan(conn, %{"payload" => payload}) do
    case CustomerPayments.scan_qr(payload) do
      {:ok, qr_info} ->
        conn
        |> put_status(:ok)
        |> json(%{success: true, data: qr_info})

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

      {:error, :merchant_suspended} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{
          success: false,
          error: %{
            code: "merchant_suspended",
            message: "The merchant is currently suspended"
          }
        })

      {:error, reason} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{
          success: false,
          error: %{
            code: to_string(reason),
            message: "An error occurred processing the QR code"
          }
        })
    end
  end
end
