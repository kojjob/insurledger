defmodule InsurLedgerWeb.Api.V1.KYCJSON do
  @moduledoc """
  JSON rendering for KYC API responses.
  """

  alias InsurLedger.Insurance.Agent

  @doc """
  Renders various KYC response templates.

  ## Supported templates:
  - `"initiated.json"` - KYC initiation response
  - `"status.json"` - KYC status response
  """
  def render(template, assigns)

  def render("initiated.json", %{agent: agent, kyc_reference: kyc_reference, message: message}) do
    %{
      success: true,
      message: message,
      data: %{
        kyc_reference: kyc_reference,
        status: agent.kyc_status,
        status_display: humanize_kyc_status(agent.kyc_status),
        submitted_at: agent.kyc_submitted_at,
        next_steps: next_steps_message(agent.kyc_status)
      }
    }
  end

  def render("status.json", %{agent: agent}) do
    %{
      success: true,
      data: %{
        kyc_status: agent.kyc_status,
        kyc_status_display: humanize_kyc_status(agent.kyc_status),
        agent_status: agent.status,
        agent_status_display: humanize_agent_status(agent.status),
        can_sell_policies: Agent.can_sell_policies?(agent),
        id_type: agent.id_type,
        id_number_masked: mask_id_number(agent.id_number),
        submitted_at: agent.kyc_submitted_at,
        verified_at: agent.kyc_verified_at,
        status_reason: agent.status_reason,
        next_steps: next_steps_message(agent.kyc_status),
        verification_progress: verification_progress(agent.kyc_status)
      }
    }
  end

  # =============================================================================
  # Private Helpers
  # =============================================================================

  defp humanize_kyc_status(:not_started), do: "Not Started"
  defp humanize_kyc_status(:pending), do: "Pending Verification"
  defp humanize_kyc_status(:verified), do: "Verified"
  defp humanize_kyc_status(:failed), do: "Verification Failed"
  defp humanize_kyc_status(:manual_review), do: "Under Review"
  defp humanize_kyc_status(status), do: to_string(status) |> String.capitalize()

  defp humanize_agent_status(:pending_kyc), do: "Pending KYC"
  defp humanize_agent_status(:kyc_submitted), do: "KYC Submitted"
  defp humanize_agent_status(:kyc_failed), do: "KYC Failed"
  defp humanize_agent_status(:active), do: "Active"
  defp humanize_agent_status(:suspended), do: "Suspended"
  defp humanize_agent_status(status), do: to_string(status) |> String.capitalize()

  defp next_steps_message(:not_started) do
    "Please submit your ID document to begin the verification process."
  end

  defp next_steps_message(:pending) do
    "Your documents are being verified. This usually takes 1-2 business days."
  end

  defp next_steps_message(:verified) do
    "Your identity has been verified. You can now sell policies."
  end

  defp next_steps_message(:failed) do
    "Your verification failed. Please review the reason and resubmit your documents."
  end

  defp next_steps_message(:manual_review) do
    "Your documents require additional review. We'll notify you when complete."
  end

  defp next_steps_message(_) do
    "Please contact support for assistance."
  end

  defp verification_progress(:not_started), do: 0
  defp verification_progress(:pending), do: 50
  defp verification_progress(:manual_review), do: 75
  defp verification_progress(:verified), do: 100
  defp verification_progress(:failed), do: 0
  defp verification_progress(_), do: 0

  defp mask_id_number(nil), do: nil

  defp mask_id_number(id_number) when is_binary(id_number) do
    len = String.length(id_number)

    if len <= 4 do
      String.duplicate("*", len)
    else
      visible_chars = 4
      masked_len = len - visible_chars
      String.duplicate("*", masked_len) <> String.slice(id_number, -visible_chars, visible_chars)
    end
  end
end
