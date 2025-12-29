defmodule InsurLedgerWeb.FallbackController do
  @moduledoc """
  Translates controller action results into valid `Plug.Conn` responses.

  Used as the fallback controller for API endpoints.
  """
  use InsurLedgerWeb, :controller

  def call(conn, {:error, :not_found}) do
    conn
    |> put_status(:not_found)
    |> put_view(json: InsurLedgerWeb.ErrorJSON)
    |> render(:error, %{message: "Resource not found"})
  end

  def call(conn, {:error, :profile_not_found}) do
    conn
    |> put_status(:not_found)
    |> put_view(json: InsurLedgerWeb.ErrorJSON)
    |> render(:error, %{message: "P2P profile not found. Call GET /api/p2p/profile first."})
  end

  def call(conn, {:error, :intent_not_found}) do
    conn
    |> put_status(:not_found)
    |> put_view(json: InsurLedgerWeb.ErrorJSON)
    |> render(:error, %{message: "Transfer intent not found"})
  end

  def call(conn, {:error, :recipient_not_found}) do
    conn
    |> put_status(:not_found)
    |> put_view(json: InsurLedgerWeb.ErrorJSON)
    |> render(:error, %{message: "Recipient not found"})
  end

  def call(conn, {:error, :not_authorized}) do
    conn
    |> put_status(:forbidden)
    |> put_view(json: InsurLedgerWeb.ErrorJSON)
    |> render(:error, %{message: "Not authorized to access this resource"})
  end

  def call(conn, {:error, :already_committed}) do
    conn
    |> put_status(:conflict)
    |> put_view(json: InsurLedgerWeb.ErrorJSON)
    |> render(:error, %{message: "Transfer already committed"})
  end

  def call(conn, {:error, :invalid_status}) do
    conn
    |> put_status(:conflict)
    |> put_view(json: InsurLedgerWeb.ErrorJSON)
    |> render(:error, %{message: "Invalid transfer status for this operation"})
  end

  def call(conn, {:error, :cannot_cancel}) do
    conn
    |> put_status(:conflict)
    |> put_view(json: InsurLedgerWeb.ErrorJSON)
    |> render(:error, %{message: "Cannot cancel this transfer"})
  end

  def call(conn, {:error, :invalid_pin}) do
    conn
    |> put_status(:unauthorized)
    |> put_view(json: InsurLedgerWeb.ErrorJSON)
    |> render(:error, %{message: "Invalid PIN"})
  end

  def call(conn, {:error, :daily_limit_exceeded}) do
    conn
    |> put_status(:forbidden)
    |> put_view(json: InsurLedgerWeb.ErrorJSON)
    |> render(:error, %{message: "Daily transfer limit exceeded"})
  end

  def call(conn, {:error, :sender_not_found}) do
    conn
    |> put_status(:not_found)
    |> put_view(json: InsurLedgerWeb.ErrorJSON)
    |> render(:error, %{message: "Sender account not found"})
  end

  def call(conn, {:error, :sender_inactive}) do
    conn
    |> put_status(:forbidden)
    |> put_view(json: InsurLedgerWeb.ErrorJSON)
    |> render(:error, %{message: "Sender account is inactive"})
  end

  def call(conn, {:error, :recipient_inactive}) do
    conn
    |> put_status(:forbidden)
    |> put_view(json: InsurLedgerWeb.ErrorJSON)
    |> render(:error, %{message: "Recipient account is inactive"})
  end

  def call(conn, {:error, :amount_required}) do
    conn
    |> put_status(:bad_request)
    |> put_view(json: InsurLedgerWeb.ErrorJSON)
    |> render(:error, %{message: "Amount is required for static QR codes"})
  end

  def call(conn, {:error, :invalid_amount}) do
    conn
    |> put_status(:bad_request)
    |> put_view(json: InsurLedgerWeb.ErrorJSON)
    |> render(:error, %{message: "Invalid amount"})
  end

  def call(conn, {:error, :invalid_encoding}) do
    conn
    |> put_status(:bad_request)
    |> put_view(json: InsurLedgerWeb.ErrorJSON)
    |> render(:error, %{message: "Invalid QR code encoding"})
  end

  def call(conn, {:error, :invalid_json}) do
    conn
    |> put_status(:bad_request)
    |> put_view(json: InsurLedgerWeb.ErrorJSON)
    |> render(:error, %{message: "Invalid QR code payload"})
  end

  def call(conn, {:error, :invalid_payload}) do
    conn
    |> put_status(:bad_request)
    |> put_view(json: InsurLedgerWeb.ErrorJSON)
    |> render(:error, %{message: "Invalid QR code payload structure"})
  end

  def call(conn, {:error, :invalid_signature}) do
    conn
    |> put_status(:bad_request)
    |> put_view(json: InsurLedgerWeb.ErrorJSON)
    |> render(:error, %{message: "QR code signature is invalid or expired"})
  end

  def call(conn, {:error, %Ecto.Changeset{} = changeset}) do
    conn
    |> put_status(:unprocessable_entity)
    |> put_view(json: InsurLedgerWeb.ChangesetJSON)
    |> render(:error, changeset: changeset)
  end

  def call(conn, {:error, reason}) when is_atom(reason) do
    conn
    |> put_status(:bad_request)
    |> put_view(json: InsurLedgerWeb.ErrorJSON)
    |> render(:error, %{message: "Error: #{reason}"})
  end
end
