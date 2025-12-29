defmodule InsurLedgerWeb.Api.P2P.IntentController do
  @moduledoc """
  API controller for P2P transfer intents.

  Handles intent creation, confirmation, and cancellation.
  """
  use InsurLedgerWeb, :controller

  alias InsurLedger.P2P

  action_fallback InsurLedgerWeb.FallbackController

  @doc """
  POST /api/p2p/intents

  Creates a new transfer intent.

  ## Request Body

      {
        "to_public_id": "uuid",
        "amount_cents": 5000,
        "currency": "GHS",
        "idempotency_key": "unique-key",
        "reference": "optional memo"
      }

  Or with QR payload:

      {
        "qr_payload": "base64-encoded-qr",
        "amount_cents": 5000,  // Only for static QR
        "idempotency_key": "unique-key"
      }
  """
  def create(conn, %{"qr_payload" => qr_payload} = params) do
    user_id = conn.assigns.current_user_id

    opts = %{
      amount: params["amount_cents"],
      currency: params["currency"] || "GHS",
      idempotency_key: params["idempotency_key"] || Ecto.UUID.generate(),
      reference: params["reference"]
    }

    with {:ok, intent} <- P2P.create_intent_from_qr(user_id, qr_payload, opts) do
      conn
      |> put_status(:created)
      |> render(:show, intent: intent)
    end
  end

  def create(conn, %{"to_public_id" => to_public_id, "amount_cents" => amount_cents} = params) do
    user_id = conn.assigns.current_user_id

    with {:ok, recipient} <- get_recipient_by_public_id(to_public_id) do
      attrs = %{
        from_user_id: user_id,
        to_user_id: recipient.user_id,
        amount_cents: amount_cents,
        currency: params["currency"] || "GHS",
        idempotency_key: params["idempotency_key"] || Ecto.UUID.generate(),
        reference: params["reference"]
      }

      case P2P.create_intent(attrs) do
        {:ok, intent} ->
          conn
          |> put_status(:created)
          |> render(:show, intent: intent)

        {:error, reason} ->
          {:error, reason}
      end
    end
  end

  def create(conn, _params) do
    conn
    |> put_status(:bad_request)
    |> json(%{error: "Either qr_payload or (to_public_id + amount_cents) required"})
  end

  @doc """
  GET /api/p2p/intents/:id

  Gets a specific transfer intent.
  """
  def show(conn, %{"id" => id}) do
    user_id = conn.assigns.current_user_id

    case P2P.get_intent(id, user_id) do
      nil ->
        {:error, :intent_not_found}

      intent ->
        conn
        |> put_status(:ok)
        |> render(:show, intent: intent)
    end
  end

  @doc """
  POST /api/p2p/intents/:id/confirm

  Confirms a transfer intent with PIN verification.

  ## Request Body

      {
        "pin": "1234"
      }
  """
  def confirm(conn, %{"id" => id, "pin" => pin}) do
    user_id = conn.assigns.current_user_id

    with {:ok, %{intent: intent, transfer: transfer}} <- P2P.confirm_intent(id, user_id, pin) do
      conn
      |> put_status(:ok)
      |> render(:confirmed, intent: intent, transfer: transfer)
    end
  end

  def confirm(conn, %{"id" => _id}) do
    conn
    |> put_status(:bad_request)
    |> json(%{error: "PIN required"})
  end

  @doc """
  POST /api/p2p/intents/:id/cancel

  Cancels a pending transfer intent.
  """
  def cancel(conn, %{"id" => id}) do
    user_id = conn.assigns.current_user_id

    with {:ok, intent} <- P2P.cancel_intent(id, user_id) do
      conn
      |> put_status(:ok)
      |> render(:show, intent: intent)
    end
  end

  @doc """
  GET /api/p2p/intents

  Lists pending transfer intents for the current user.
  """
  def index(conn, params) do
    user_id = conn.assigns.current_user_id
    limit = parse_limit(params["limit"], 50)

    intents = P2P.list_pending_intents(user_id, limit: limit)

    conn
    |> put_status(:ok)
    |> render(:index, intents: intents)
  end

  # Helpers

  defp get_recipient_by_public_id(public_id) do
    case P2P.get_profile_by_public_id(public_id) do
      nil -> {:error, :recipient_not_found}
      profile -> {:ok, profile}
    end
  end

  defp parse_limit(nil, default), do: default
  defp parse_limit(limit, default) when is_binary(limit) do
    case Integer.parse(limit) do
      {n, _} when n > 0 and n <= 100 -> n
      _ -> default
    end
  end
  defp parse_limit(limit, _default) when is_integer(limit) and limit > 0 and limit <= 100, do: limit
  defp parse_limit(_, default), do: default
end
