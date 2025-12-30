defmodule InsurLedgerWeb.Api.FallbackController do
  @moduledoc """
  Fallback controller for API error handling.

  Translates common error tuples into proper JSON API responses.
  Used by controllers with `action_fallback InsurLedgerWeb.Api.FallbackController`.

  ## Supported Error Formats

  - `{:error, :not_found}` → 404
  - `{:error, :unauthenticated, message}` → 401
  - `{:error, :unauthorized, message}` → 403
  - `{:error, :invalid_token, message}` → 401
  - `{:error, :token_expired, message}` → 401
  - `{:error, :already_verified, message}` → 409
  - `{:error, :bad_request, message}` → 400
  - `{:error, :internal_error, message}` → 500
  - `{:error, %Ecto.Changeset{}}` → 422
  """

  use InsurLedgerWeb, :controller

  alias InsurLedgerWeb.Api.ErrorJSON

  @doc """
  Handles error tuples and returns appropriate JSON responses.

  ## Supported Patterns
  - `{:error, :not_found}` → 404 Not Found
  - `{:error, :unauthenticated, message}` → 401 Unauthorized
  - `{:error, :unauthorized, message}` → 403 Forbidden
  - `{:error, :invalid_token, message}` → 401 Unauthorized
  - `{:error, :token_expired, message}` → 401 Unauthorized
  - `{:error, :already_verified, message}` → 409 Conflict
  - `{:error, :bad_request, message}` → 400 Bad Request
  - `{:error, :internal_error, message}` → 500 Internal Server Error
  - `{:error, %Ecto.Changeset{}}` → 422 Unprocessable Entity
  - `{:error, atom}` → 400 Bad Request (catch-all for other atoms)
  """
  def call(conn, error)

  def call(conn, {:error, :not_found}) do
    conn
    |> put_status(:not_found)
    |> put_view(json: ErrorJSON)
    |> render(:error,
      error: :not_found,
      message: "Resource not found",
      code: "NOT_FOUND_001"
    )
  end

  def call(conn, {:error, :unauthenticated, message}) do
    conn
    |> put_status(:unauthorized)
    |> put_view(json: ErrorJSON)
    |> render(:error,
      error: :unauthenticated,
      message: message,
      code: "AUTH_001"
    )
  end

  def call(conn, {:error, :unauthorized, message}) do
    conn
    |> put_status(:forbidden)
    |> put_view(json: ErrorJSON)
    |> render(:error,
      error: :unauthorized,
      message: message,
      code: "AUTH_006"
    )
  end

  def call(conn, {:error, :invalid_token, message}) do
    conn
    |> put_status(:unauthorized)
    |> put_view(json: ErrorJSON)
    |> render(:error,
      error: :invalid_token,
      message: message,
      code: "AUTH_002"
    )
  end

  def call(conn, {:error, :token_expired, message}) do
    conn
    |> put_status(:unauthorized)
    |> put_view(json: ErrorJSON)
    |> render(:error,
      error: :token_expired,
      message: message,
      code: "AUTH_003"
    )
  end

  def call(conn, {:error, :already_verified, message}) do
    conn
    |> put_status(:conflict)
    |> put_view(json: ErrorJSON)
    |> render(:error,
      error: :already_verified,
      message: message,
      code: "KYC_002"
    )
  end

  def call(conn, {:error, :bad_request, message}) do
    conn
    |> put_status(:bad_request)
    |> put_view(json: ErrorJSON)
    |> render(:error,
      error: :bad_request,
      message: message,
      code: "ERROR_002"
    )
  end

  def call(conn, {:error, :internal_error, message}) do
    conn
    |> put_status(:internal_server_error)
    |> put_view(json: ErrorJSON)
    |> render(:error,
      error: :internal_error,
      message: message,
      code: "SERVER_001"
    )
  end

  def call(conn, {:error, %Ecto.Changeset{} = changeset}) do
    conn
    |> put_status(:unprocessable_entity)
    |> put_view(json: ErrorJSON)
    |> render(:validation_error, changeset: changeset)
  end

  def call(conn, {:error, error}) when is_atom(error) do
    conn
    |> put_status(:bad_request)
    |> put_view(json: ErrorJSON)
    |> render(:error,
      error: error,
      message: humanize_error(error),
      code: "ERROR_001"
    )
  end

  # =============================================================================
  # Private Helpers
  # =============================================================================

  defp humanize_error(error) when is_atom(error) do
    error
    |> Atom.to_string()
    |> String.replace("_", " ")
    |> String.capitalize()
  end
end
