defmodule InsurLedger.Guardian.ErrorHandler do
  @moduledoc """
  Guardian error handler for Agent Mobile API authentication.

  Handles authentication failures and returns appropriate JSON responses
  for the mobile app to handle.
  """

  import Plug.Conn
  alias Phoenix.Controller

  @behaviour Guardian.Plug.ErrorHandler

  @impl Guardian.Plug.ErrorHandler
  def auth_error(conn, {type, reason}, _opts) do
    {status, error_type, message} = error_response(type, reason)

    conn
    |> put_status(status)
    |> Controller.put_view(json: InsurLedgerWeb.Api.ErrorJSON)
    |> Controller.render(:error,
      error: error_type,
      message: message,
      code: error_code(type)
    )
    |> halt()
  end

  # Map error types to HTTP status codes and messages
  defp error_response(:unauthenticated, _reason) do
    {401, :unauthenticated, "Authentication required. Please log in."}
  end

  defp error_response(:invalid_token, _reason) do
    {401, :invalid_token, "Invalid or malformed token."}
  end

  defp error_response(:token_expired, _reason) do
    {401, :token_expired, "Your session has expired. Please log in again."}
  end

  defp error_response(:no_resource_found, _reason) do
    {401, :no_resource_found, "Account not found. Please contact support."}
  end

  defp error_response(:already_authenticated, _reason) do
    {400, :already_authenticated, "Already authenticated."}
  end

  defp error_response(:unauthorized, reason) when is_binary(reason) do
    {403, :unauthorized, reason}
  end

  defp error_response(:unauthorized, _reason) do
    {403, :unauthorized, "You do not have permission to access this resource."}
  end

  defp error_response(type, reason) when is_binary(reason) do
    {401, type, reason}
  end

  defp error_response(type, _reason) do
    {401, type, "Authentication failed."}
  end

  # Error codes for mobile app to handle programmatically
  defp error_code(:unauthenticated), do: "AUTH_001"
  defp error_code(:invalid_token), do: "AUTH_002"
  defp error_code(:token_expired), do: "AUTH_003"
  defp error_code(:no_resource_found), do: "AUTH_004"
  defp error_code(:already_authenticated), do: "AUTH_005"
  defp error_code(:unauthorized), do: "AUTH_006"
  defp error_code(_), do: "AUTH_999"
end
