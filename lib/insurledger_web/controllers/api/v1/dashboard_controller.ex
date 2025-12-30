defmodule InsurLedgerWeb.Api.V1.DashboardController do
  @moduledoc """
  Dashboard controller for the Agent Mobile API.

  Provides an aggregated view of the agent's:
  - Performance statistics
  - Recent policies
  - Recent commissions
  - Account balance

  All endpoints require authentication via the AgentAuth plug.
  """

  use InsurLedgerWeb, :controller

  alias InsurLedger.Insurance.{Agents, Policies, Commissions}
  alias InsurLedger.Repo

  action_fallback InsurLedgerWeb.Api.FallbackController

  @doc """
  Returns comprehensive dashboard data for the current agent.

  Aggregates statistics, recent activity, and balance information
  for display on the mobile app's main dashboard screen.

  ## Response

      {
        "success": true,
        "data": {
          "agent": {
            "id": "...",
            "full_name": "John Doe",
            "status": "active",
            "kyc_status": "verified"
          },
          "stats": {
            "policies_count": 45,
            "active_policies_count": 32,
            "pending_commission": 125000,
            "total_earned": 2500000
          },
          "balance": 125000,
          "balance_formatted": "GH₵1,250.00",
          "recent_policies": [...],
          "recent_commissions": [...]
        }
      }
  """
  def index(conn, _params) do
    agent =
      conn.assigns.current_agent
      |> Repo.preload([:broker])

    # Get agent statistics
    stats = Agents.get_agent_stats(agent)

    # Get commission balance
    balance = get_balance(agent)

    # Get recent policies (last 5)
    recent_policies = get_recent_policies(agent)

    # Get recent commissions (last 5)
    recent_commissions = get_recent_commissions(agent)

    conn
    |> put_status(:ok)
    |> render(:index,
      agent: agent,
      stats: stats,
      balance: balance,
      recent_policies: recent_policies,
      recent_commissions: recent_commissions
    )
  end

  # =============================================================================
  # Private Helpers
  # =============================================================================

  defp get_balance(agent) do
    case Agents.get_agent_balance(agent) do
      {:ok, bal} -> bal
      {:error, _} -> 0
    end
  end

  defp get_recent_policies(agent) do
    case Policies.list_policies_for_agent(agent.id, limit: 5) do
      {:ok, policies} -> policies
      _ -> []
    end
  end

  defp get_recent_commissions(agent) do
    case Commissions.list_commissions_for_recipient("agent", agent.id, limit: 5) do
      {:ok, commissions} -> commissions
      _ -> []
    end
  end
end
