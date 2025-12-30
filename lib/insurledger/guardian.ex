defmodule InsurLedger.Guardian do
  @moduledoc """
  Guardian implementation for JWT authentication.

  Used for Agent Mobile API authentication with:
  - Access tokens (short-lived, 1 hour)
  - Refresh tokens (long-lived, 30 days)
  """

  use Guardian, otp_app: :insurledger

  alias InsurLedger.Insurance.Agents
  alias InsurLedger.Insurance.Agent

  @doc """
  Returns the subject for the token.
  For agents, we use "agent:<id>".
  """
  def subject_for_token(%Agent{} = agent, _claims) do
    {:ok, "agent:#{agent.id}"}
  end

  def subject_for_token(_, _) do
    {:error, :invalid_resource}
  end

  @doc """
  Returns the resource from the claims.
  Looks up the agent by ID from the subject.
  """
  def resource_from_claims(%{"sub" => "agent:" <> id}) do
    case Agents.get_agent(id) do
      nil -> {:error, :agent_not_found}
      agent -> {:ok, agent}
    end
  end

  def resource_from_claims(_claims) do
    {:error, :invalid_claims}
  end

  @doc """
  Generates access and refresh token pair for an agent.
  """
  def generate_tokens(agent) do
    with {:ok, access_token, _claims} <- encode_and_sign(agent, %{}, token_type: "access", ttl: {1, :hour}),
         {:ok, refresh_token, _claims} <- encode_and_sign(agent, %{}, token_type: "refresh", ttl: {30, :day}) do
      {:ok, %{access_token: access_token, refresh_token: refresh_token}}
    end
  end

  @doc """
  Refreshes the access token using a refresh token.
  """
  def refresh_access_token(refresh_token) do
    with {:ok, _old_claims, {new_token, _new_claims}} <- refresh(refresh_token, ttl: {1, :hour}) do
      {:ok, new_token}
    end
  end

  @doc """
  Verifies a token and returns the agent.
  """
  def verify_token(token) do
    with {:ok, claims} <- decode_and_verify(token),
         {:ok, agent} <- resource_from_claims(claims) do
      {:ok, agent, claims}
    end
  end
end
