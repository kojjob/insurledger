defmodule InsurLedgerWeb.Api.V1.ProfileController do
  @moduledoc """
  Profile controller for the Agent Mobile API.

  Provides endpoints for:
  - Viewing agent profile
  - Updating agent profile

  All endpoints require authentication via the AgentAuth plug.
  """

  use InsurLedgerWeb, :controller

  alias InsurLedger.Insurance.Agents
  alias InsurLedger.Repo

  action_fallback InsurLedgerWeb.Api.FallbackController

  @doc """
  Returns the current agent's profile.

  ## Response

      {
        "success": true,
        "data": {
          "agent": { ... },
          "broker": { ... }
        }
      }
  """
  def show(conn, _params) do
    agent =
      conn.assigns.current_agent
      |> Repo.preload([:broker, :commission_account])

    conn
    |> put_status(:ok)
    |> render(:show, agent: agent)
  end

  @doc """
  Updates the current agent's profile.

  ## Request Body

      {
        "first_name": "John",
        "last_name": "Doe",
        "email": "john@example.com",
        "phone": "+233244123456"
      }

  ## Response

      {
        "success": true,
        "message": "Profile updated successfully",
        "data": {
          "agent": { ... }
        }
      }
  """
  def update(conn, params) do
    agent = conn.assigns.current_agent

    # Only allow updating these fields
    update_params = Map.take(params, ["first_name", "last_name", "email", "phone"])

    with {:ok, updated_agent} <- Agents.update_agent_profile(agent, update_params) do
      updated_agent = Repo.preload(updated_agent, [:broker, :commission_account])

      conn
      |> put_status(:ok)
      |> render(:update, agent: updated_agent, message: "Profile updated successfully")
    end
  end

  @doc """
  Returns the agent's statistics (policies count, earnings, etc.).

  ## Response

      {
        "success": true,
        "data": {
          "stats": {
            "policies_count": 45,
            "active_policies_count": 32,
            "pending_commission": 125000,
            "total_earned": 2500000
          },
          "balance": 125000
        }
      }
  """
  def stats(conn, _params) do
    agent = conn.assigns.current_agent

    stats = Agents.get_agent_stats(agent)
    balance_result = Agents.get_agent_balance(agent)

    balance =
      case balance_result do
        {:ok, bal} -> bal
        {:error, _} -> 0
      end

    conn
    |> put_status(:ok)
    |> render(:stats, stats: stats, balance: balance)
  end
end
