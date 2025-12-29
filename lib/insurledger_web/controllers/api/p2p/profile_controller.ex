defmodule InsurLedgerWeb.Api.P2P.ProfileController do
  @moduledoc """
  API controller for P2P profile management.

  Handles profile creation, updates, and QR code generation.
  """
  use InsurLedgerWeb, :controller

  alias InsurLedger.P2P

  action_fallback InsurLedgerWeb.FallbackController

  @doc """
  GET /api/p2p/profile

  Gets or creates the current user's P2P profile.
  """
  def show(conn, _params) do
    user_id = conn.assigns.current_user_id

    case P2P.get_or_create_profile(user_id) do
      {:ok, profile} ->
        conn
        |> put_status(:ok)
        |> render(:show, profile: profile)

      {:error, changeset} ->
        conn
        |> put_status(:unprocessable_entity)
        |> put_view(json: InsurLedgerWeb.ChangesetJSON)
        |> render(:error, changeset: changeset)
    end
  end

  @doc """
  PATCH /api/p2p/profile

  Updates the current user's profile (display_name, handle).
  """
  def update(conn, params) do
    user_id = conn.assigns.current_user_id

    with {:ok, profile} <- get_profile_or_error(user_id),
         {:ok, updated} <- P2P.update_profile(profile, params) do
      conn
      |> put_status(:ok)
      |> render(:show, profile: updated)
    end
  end

  @doc """
  GET /api/p2p/profile/qr

  Gets a static QR code payload for the current user.
  """
  def qr(conn, _params) do
    user_id = conn.assigns.current_user_id

    with {:ok, profile} <- get_profile_or_error(user_id) do
      payload = P2P.encode_static_qr(profile)

      conn
      |> put_status(:ok)
      |> json(%{qr_payload: payload, type: "static"})
    end
  end

  @doc """
  POST /api/p2p/profile/qr

  Creates a dynamic QR code payload with a specific amount.
  """
  def create_qr(conn, %{"amount_cents" => amount_cents}) when is_integer(amount_cents) and amount_cents > 0 do
    user_id = conn.assigns.current_user_id

    with {:ok, profile} <- get_profile_or_error(user_id) do
      payload = P2P.encode_dynamic_qr(profile, amount_cents)

      conn
      |> put_status(:created)
      |> json(%{qr_payload: payload, type: "dynamic", amount_cents: amount_cents})
    end
  end

  def create_qr(conn, _params) do
    conn
    |> put_status(:bad_request)
    |> json(%{error: "amount_cents must be a positive integer"})
  end

  @doc """
  POST /api/p2p/profile/regenerate-qr

  Regenerates the QR version, invalidating all previous dynamic QRs.
  """
  def regenerate_qr(conn, _params) do
    user_id = conn.assigns.current_user_id

    with {:ok, profile} <- get_profile_or_error(user_id),
         {:ok, updated} <- P2P.regenerate_qr(profile) do
      conn
      |> put_status(:ok)
      |> render(:show, profile: updated)
    end
  end

  @doc """
  GET /api/p2p/profile/lookup

  Looks up a profile by public_id or handle.
  """
  def lookup(conn, %{"public_id" => public_id}) do
    case P2P.get_profile_by_public_id(public_id) do
      nil ->
        conn
        |> put_status(:not_found)
        |> json(%{error: "Profile not found"})

      profile ->
        conn
        |> put_status(:ok)
        |> render(:public, profile: profile)
    end
  end

  def lookup(conn, %{"handle" => handle}) do
    case P2P.get_profile_by_handle(handle) do
      nil ->
        conn
        |> put_status(:not_found)
        |> json(%{error: "Profile not found"})

      profile ->
        conn
        |> put_status(:ok)
        |> render(:public, profile: profile)
    end
  end

  def lookup(conn, _params) do
    conn
    |> put_status(:bad_request)
    |> json(%{error: "public_id or handle required"})
  end

  # Helpers

  defp get_profile_or_error(user_id) do
    case P2P.get_profile_by_user_id(user_id) do
      nil -> {:error, :profile_not_found}
      profile -> {:ok, profile}
    end
  end
end
