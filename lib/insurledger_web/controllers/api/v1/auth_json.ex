defmodule InsurLedgerWeb.Api.V1.AuthJSON do
  @moduledoc """
  JSON rendering for Auth API responses.

  Provides consistent response format for authentication operations:
  - Registration success
  - Login success
  - Invitation acceptance
  - Token refresh
  """

  alias InsurLedger.Insurance.Agent
  alias InsurLedger.Insurance.AgentInvitation

  @doc """
  Renders various authentication response templates.

  ## Supported templates:
  - `"auth_success.json"` - Successful login/register response
  - `"invitation_accepted.json"` - Successful invitation acceptance
  - `"token_refreshed.json"` - Token refresh response
  """
  def render(template, assigns)

  def render("auth_success.json", %{agent: agent, tokens: tokens, message: message}) do
    %{
      success: true,
      message: message,
      data: %{
        agent: render_agent(agent),
        tokens: render_tokens(tokens)
      }
    }
  end

  def render("invitation_accepted.json", %{
        agent: agent,
        invitation: invitation,
        tokens: tokens,
        message: message
      }) do
    %{
      success: true,
      message: message,
      data: %{
        agent: render_agent(agent),
        invitation: render_invitation(invitation),
        tokens: render_tokens(tokens)
      }
    }
  end

  def render("token_refreshed.json", %{access_token: access_token}) do
    %{
      success: true,
      data: %{
        access_token: access_token
      }
    }
  end

  # =============================================================================
  # Private Helpers
  # =============================================================================

  defp render_agent(%Agent{} = agent) do
    %{
      id: agent.id,
      agent_code: agent.agent_code,
      first_name: agent.first_name,
      last_name: agent.last_name,
      full_name: "#{agent.first_name} #{agent.last_name}",
      phone: agent.phone,
      email: agent.email,
      status: agent.status,
      kyc_status: agent.kyc_status,
      commission_rate: agent.commission_rate,
      broker_id: agent.broker_id,
      inserted_at: agent.inserted_at,
      updated_at: agent.updated_at
    }
  end

  defp render_invitation(%AgentInvitation{} = invitation) do
    %{
      id: invitation.id,
      broker_id: invitation.broker_id,
      first_name: invitation.first_name,
      last_name: invitation.last_name,
      commission_rate: invitation.commission_rate,
      accepted_at: invitation.accepted_at
    }
  end

  defp render_tokens(%{access_token: access_token, refresh_token: refresh_token}) do
    %{
      access_token: access_token,
      refresh_token: refresh_token,
      token_type: "Bearer",
      expires_in: 3600
    }
  end
end
