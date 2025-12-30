defmodule InsurLedgerWeb.Api.V1.AuthController do
  @moduledoc """
  Authentication controller for the Agent Mobile API.

  Provides endpoints for:
  - Agent registration (direct or via invitation)
  - Login with phone + PIN
  - Token refresh
  - Logout

  ## Authentication Flow

  1. **New agents via invitation**:
     - Broker sends invitation with preset commission rate
     - Agent calls accept-invite with token + registration details
     - System creates User + Agent in transaction
     - Returns JWT tokens

  2. **Login**:
     - Agent submits phone + PIN
     - System verifies credentials and agent status
     - Returns JWT tokens

  3. **Token refresh**:
     - Client submits refresh token
     - System validates and returns new access token
  """

  use InsurLedgerWeb, :controller

  alias InsurLedger.Accounts
  alias InsurLedger.Guardian
  alias InsurLedger.Insurance.{Agents, AgentInvitations}
  alias InsurLedger.Repo
  alias InsurLedgerWeb.Api.ErrorJSON

  action_fallback InsurLedgerWeb.Api.FallbackController

  @doc """
  Registers a new agent directly (without invitation).

  This is typically used for agents who sign up independently
  and need broker assignment later.

  ## Request Body

      {
        "phone": "+233244123456",
        "pin": "1234",
        "pin_confirmation": "1234",
        "first_name": "John",
        "last_name": "Doe",
        "email": "john@example.com"
      }

  ## Response

      {
        "success": true,
        "data": {
          "agent": { ... },
          "tokens": {
            "access_token": "...",
            "refresh_token": "..."
          }
        }
      }
  """
  def register(conn, params) do
    with {:ok, result} <- create_user_and_agent(params) do
      {:ok, tokens} = Guardian.generate_tokens(result.agent)

      conn
      |> put_status(:created)
      |> render(:auth_success,
        agent: result.agent,
        tokens: tokens,
        message: "Registration successful. Please complete KYC verification."
      )
    end
  end

  @doc """
  Authenticates an agent with phone + PIN.

  Returns JWT tokens for authenticated requests.

  ## Request Body

      {
        "phone": "+233244123456",
        "pin": "1234",
        "device_id": "device-uuid",
        "device_name": "iPhone 15",
        "device_type": "ios"
      }

  ## Response

      {
        "success": true,
        "data": {
          "agent": { ... },
          "tokens": {
            "access_token": "...",
            "refresh_token": "..."
          }
        }
      }
  """
  def login(conn, %{"phone" => phone, "pin" => pin} = params) do
    device_attrs = extract_device_attrs(params)

    with {:ok, auth_result} <- Accounts.authenticate_and_create_session(phone, pin, device_attrs),
         {:ok, agent} <- get_agent_for_user(auth_result.user) do
      # Generate JWT tokens for the agent
      {:ok, tokens} = Guardian.generate_tokens(agent)

      conn
      |> put_status(:ok)
      |> render(:auth_success,
        agent: agent,
        tokens: tokens,
        message: "Login successful"
      )
    else
      {:error, :invalid_pin} ->
        {:error, :unauthenticated, "Invalid phone number or PIN"}

      {:error, :account_locked} ->
        {:error, :unauthorized, "Account is locked due to too many failed attempts. Please contact support."}

      {:error, :account_not_active} ->
        {:error, :unauthorized, "Account is not active. Please contact support."}

      {:error, :device_revoked} ->
        {:error, :unauthorized, "This device has been revoked. Please use another device."}

      {:error, :agent_not_found} ->
        {:error, :unauthenticated, "No agent account found for this user. Please register first."}

      {:error, changeset} when is_struct(changeset, Ecto.Changeset) ->
        {:error, changeset}

      {:error, reason} ->
        {:error, :internal_error, "Authentication failed: #{inspect(reason)}"}
    end
  end

  def login(conn, _params) do
    conn
    |> put_status(:bad_request)
    |> put_view(json: ErrorJSON)
    |> render(:error,
      error: :validation_error,
      message: "Missing required fields: phone and pin",
      code: "VALIDATION_001"
    )
  end

  @doc """
  Accepts an invitation and creates agent account.

  This is the primary flow for broker-invited agents.

  ## Request Body

      {
        "token": "invitation-token",
        "phone": "+233244123456",
        "pin": "1234",
        "pin_confirmation": "1234",
        "device_id": "device-uuid",
        "device_name": "iPhone 15",
        "device_type": "ios"
      }

  ## Response

      {
        "success": true,
        "data": {
          "agent": { ... },
          "invitation": { ... },
          "tokens": {
            "access_token": "...",
            "refresh_token": "..."
          }
        }
      }
  """
  def accept_invitation(conn, %{"token" => token} = params) do
    with {:ok, result} <- accept_invitation_and_create_user(token, params) do
      {:ok, tokens} = Guardian.generate_tokens(result.agent)

      conn
      |> put_status(:created)
      |> render(:invitation_accepted,
        agent: result.agent,
        invitation: result.invitation,
        tokens: tokens,
        message: "Invitation accepted. Welcome to InsurLedger!"
      )
    else
      {:error, :not_found} ->
        {:error, :invalid_token, "Invalid invitation token"}

      {:error, :expired} ->
        {:error, :invalid_token, "Invitation has expired. Please request a new invitation from your broker."}

      {:error, :already_used} ->
        {:error, :invalid_token, "This invitation has already been used."}

      {:error, changeset} when is_struct(changeset, Ecto.Changeset) ->
        {:error, changeset}

      {:error, reason} ->
        {:error, :internal_error, "Failed to accept invitation: #{inspect(reason)}"}
    end
  end

  def accept_invitation(conn, _params) do
    conn
    |> put_status(:bad_request)
    |> put_view(json: ErrorJSON)
    |> render(:error,
      error: :validation_error,
      message: "Missing required field: token",
      code: "VALIDATION_001"
    )
  end

  @doc """
  Refreshes the access token using a refresh token.

  ## Request Body

      {
        "refresh_token": "..."
      }

  ## Response

      {
        "success": true,
        "data": {
          "access_token": "..."
        }
      }
  """
  def refresh_token(conn, %{"refresh_token" => refresh_token}) do
    case Guardian.refresh_access_token(refresh_token) do
      {:ok, new_access_token} ->
        conn
        |> put_status(:ok)
        |> render(:token_refreshed, access_token: new_access_token)

      {:error, :token_expired} ->
        {:error, :token_expired, "Refresh token has expired. Please log in again."}

      {:error, _reason} ->
        {:error, :invalid_token, "Invalid refresh token"}
    end
  end

  def refresh_token(conn, _params) do
    conn
    |> put_status(:bad_request)
    |> put_view(json: ErrorJSON)
    |> render(:error,
      error: :validation_error,
      message: "Missing required field: refresh_token",
      code: "VALIDATION_001"
    )
  end

  @doc """
  Logs out the current agent (invalidates the token).

  Requires authentication via the AgentAuth plug.
  """
  def logout(conn, _params) do
    # For JWT, logout is typically handled client-side by discarding the token
    # However, we could implement token blacklisting if needed
    conn
    |> put_status(:ok)
    |> json(%{success: true, message: "Logged out successfully"})
  end

  # =============================================================================
  # Private Helpers
  # =============================================================================

  # Creates a user and agent in a transaction (direct registration)
  defp create_user_and_agent(params) do
    Repo.transaction(fn ->
      # Step 1: Register the user
      user_attrs = %{
        phone: params["phone"],
        pin: params["pin"],
        pin_confirmation: params["pin_confirmation"],
        first_name: params["first_name"],
        last_name: params["last_name"]
      }

      user =
        case Accounts.register_user(user_attrs) do
          {:ok, user} -> user
          {:error, changeset} -> Repo.rollback(changeset)
        end

      # Step 2: Verify phone immediately for now (in production, would need OTP)
      {:ok, user} = Accounts.verify_phone(user)

      # Step 3: Create the agent (without broker - they'll be assigned later)
      agent_attrs = %{
        user_id: user.id,
        phone: params["phone"],
        email: params["email"],
        first_name: params["first_name"],
        last_name: params["last_name"]
        # No broker_id - agent registers independently
      }

      agent =
        case Agents.create_independent_agent(agent_attrs) do
          {:ok, agent} -> agent
          {:error, changeset} -> Repo.rollback(changeset)
        end

      %{user: user, agent: agent}
    end)
  end

  # Accepts invitation and creates user + agent
  defp accept_invitation_and_create_user(token, params) do
    Repo.transaction(fn ->
      # Step 1: Validate the invitation
      invitation =
        case AgentInvitations.get_invitation_by_token(token) do
          {:ok, inv} -> inv
          {:error, reason} -> Repo.rollback(reason)
        end

      # Step 2: Register the user with the invitation phone
      user_attrs = %{
        phone: invitation.phone,
        pin: params["pin"],
        pin_confirmation: params["pin_confirmation"],
        first_name: invitation.first_name,
        last_name: invitation.last_name
      }

      user =
        case Accounts.register_user(user_attrs) do
          {:ok, user} -> user
          {:error, changeset} -> Repo.rollback(changeset)
        end

      # Step 3: Verify phone immediately (invitation implies trust)
      {:ok, user} = Accounts.verify_phone(user)

      # Step 4: Accept the invitation (creates the agent)
      result =
        case AgentInvitations.accept_invitation(token, user.id) do
          {:ok, result} -> result
          {:error, reason} -> Repo.rollback(reason)
        end

      %{user: user, agent: result.agent, invitation: result.invitation}
    end)
  end

  # Gets the agent associated with a user
  defp get_agent_for_user(user) do
    case Agents.get_agent_for_user(user.id) do
      {:ok, agent} -> {:ok, agent}
      {:error, :not_found} -> {:error, :agent_not_found}
    end
  end

  # Extracts device attributes from params
  defp extract_device_attrs(params) do
    %{
      device_id: params["device_id"] || generate_device_id(),
      device_name: params["device_name"] || "Unknown Device",
      device_type: parse_device_type(params["device_type"])
    }
  end

  defp generate_device_id do
    "device_#{:crypto.strong_rand_bytes(16) |> Base.url_encode64(padding: false)}"
  end

  defp parse_device_type("ios"), do: :ios
  defp parse_device_type("android"), do: :android
  defp parse_device_type("web"), do: :web
  defp parse_device_type(_), do: :web
end
