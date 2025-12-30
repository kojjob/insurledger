defmodule InsurLedgerWeb.Plugs.AgentAuth do
  @moduledoc """
  Authentication plug for Agent Mobile API endpoints.

  Verifies JWT tokens from the Authorization header and loads the
  authenticated agent into the connection assigns.

  ## Usage

  In router.ex:

      pipeline :agent_api do
        plug :accepts, ["json"]
        plug InsurLedgerWeb.Plugs.AgentAuth
      end

  For optional authentication (where agent may or may not be logged in):

      plug InsurLedgerWeb.Plugs.AgentAuth, optional: true

  ## Authorization Header Format

  The client should send the JWT token in the Authorization header:

      Authorization: Bearer <token>

  ## Connection Assigns

  On successful authentication, the following assigns are set:

  - `current_agent` - The authenticated Agent struct
  - `agent_token_claims` - The decoded JWT claims
  """

  import Plug.Conn
  alias InsurLedger.Guardian
  alias Phoenix.Controller

  @behaviour Plug

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(conn, opts) do
    optional = Keyword.get(opts, :optional, false)

    case get_token_from_header(conn) do
      {:ok, token} ->
        verify_and_load_agent(conn, token, optional)

      {:error, :no_token} when optional ->
        assign_no_agent(conn)

      {:error, :no_token} ->
        auth_error(conn, :unauthenticated, "No authentication token provided")

      {:error, reason} ->
        auth_error(conn, :invalid_token, reason)
    end
  end

  # Extract Bearer token from Authorization header
  defp get_token_from_header(conn) do
    case get_req_header(conn, "authorization") do
      ["Bearer " <> token] ->
        {:ok, String.trim(token)}

      ["bearer " <> token] ->
        {:ok, String.trim(token)}

      [_other] ->
        {:error, "Invalid authorization header format. Expected: Bearer <token>"}

      [] ->
        {:error, :no_token}
    end
  end

  # Verify token and load agent
  defp verify_and_load_agent(conn, token, optional) do
    case Guardian.verify_token(token) do
      {:ok, agent, claims} ->
        verify_agent_status(conn, agent, claims)

      {:error, :token_expired} when optional ->
        assign_no_agent(conn)

      {:error, :token_expired} ->
        auth_error(conn, :token_expired, "Token has expired. Please log in again.")

      {:error, :invalid_claims} when optional ->
        assign_no_agent(conn)

      {:error, :invalid_claims} ->
        auth_error(conn, :invalid_token, "Invalid token claims")

      {:error, :agent_not_found} when optional ->
        assign_no_agent(conn)

      {:error, :agent_not_found} ->
        auth_error(conn, :no_resource_found, "Agent account not found")

      {:error, _reason} when optional ->
        assign_no_agent(conn)

      {:error, reason} when is_binary(reason) ->
        auth_error(conn, :invalid_token, reason)

      {:error, _reason} ->
        auth_error(conn, :invalid_token, "Token verification failed")
    end
  end

  # Verify agent is in a valid status
  defp verify_agent_status(conn, agent, claims) do
    case agent.status do
      :active ->
        conn
        |> assign(:current_agent, agent)
        |> assign(:agent_token_claims, claims)

      :pending_kyc ->
        # Allow access but mark as pending verification
        conn
        |> assign(:current_agent, agent)
        |> assign(:agent_token_claims, claims)
        |> assign(:agent_pending_kyc, true)

      :suspended ->
        auth_error(conn, :unauthorized, "Your account has been suspended. Please contact support.")

      :inactive ->
        auth_error(conn, :unauthorized, "Your account is inactive. Please contact your broker.")

      _other ->
        auth_error(conn, :unauthorized, "Account status invalid")
    end
  end

  # Assign no agent for optional auth
  defp assign_no_agent(conn) do
    conn
    |> assign(:current_agent, nil)
    |> assign(:agent_token_claims, nil)
  end

  # Render authentication error
  defp auth_error(conn, error_type, message) do
    conn
    |> put_status(status_code(error_type))
    |> Controller.put_view(json: InsurLedgerWeb.Api.ErrorJSON)
    |> Controller.render(:error,
      error: error_type,
      message: message,
      code: error_code(error_type)
    )
    |> halt()
  end

  defp status_code(:unauthenticated), do: 401
  defp status_code(:invalid_token), do: 401
  defp status_code(:token_expired), do: 401
  defp status_code(:no_resource_found), do: 401
  defp status_code(:unauthorized), do: 403
  defp status_code(_), do: 401

  defp error_code(:unauthenticated), do: "AUTH_001"
  defp error_code(:invalid_token), do: "AUTH_002"
  defp error_code(:token_expired), do: "AUTH_003"
  defp error_code(:no_resource_found), do: "AUTH_004"
  defp error_code(:unauthorized), do: "AUTH_006"
  defp error_code(_), do: "AUTH_999"
end
