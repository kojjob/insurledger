defmodule InsurLedgerWeb.Api.V1.KYCController do
  @moduledoc """
  KYC controller for the Agent Mobile API.

  Provides endpoints for:
  - Initiating KYC verification (submitting ID documents)
  - Checking KYC verification status

  All endpoints require authentication via the AgentAuth plug.

  KYC Flow:
  1. Agent submits ID document via `initiate`
  2. System sends to Smile Identity for verification
  3. Agent polls `status` to check verification progress
  4. Webhook updates agent status when Smile Identity responds
  """

  use InsurLedgerWeb, :controller

  alias InsurLedger.Insurance.Agents
  alias InsurLedger.Adapters.SmileIdentity
  alias InsurLedger.Repo

  require Logger

  action_fallback InsurLedgerWeb.Api.FallbackController

  @valid_id_types ["national_id", "passport", "drivers_license", "voter_id", "nin", "bvn"]

  @doc """
  Initiates KYC verification for the current agent.

  This submits the agent's ID document information to begin the
  verification process with Smile Identity.

  ## Request Body

      {
        "id_type": "national_id",
        "id_number": "GHA-123456789-0",
        "selfie_reference": "optional-smile-selfie-ref"
      }

  ## ID Types
  - national_id: Ghana Card or Nigerian NIN
  - passport: Valid passport
  - drivers_license: Valid driver's license
  - voter_id: Voter registration card

  ## Response

      {
        "success": true,
        "message": "KYC verification initiated",
        "data": {
          "kyc_reference": "KYC_abc123...",
          "status": "pending",
          "submitted_at": "2024-01-15T10:30:00Z",
          "next_steps": "Your documents are being verified..."
        }
      }
  """
  def initiate(conn, params) do
    agent = conn.assigns.current_agent |> Repo.preload(:broker)

    with :ok <- validate_can_submit_kyc(agent),
         {:ok, id_type} <- validate_id_type(params["id_type"]),
         {:ok, id_number} <- validate_id_number(params["id_number"]),
         kyc_reference <- generate_kyc_reference(),
         kyc_attrs <- build_kyc_attrs(id_type, id_number, kyc_reference, params),
         {:ok, updated_agent} <- Agents.submit_kyc(agent, kyc_attrs) do
      # Submit to Smile Identity for verification (async - webhook will update status)
      submit_to_smile_identity(updated_agent, id_type, id_number, kyc_reference, params)

      conn
      |> put_status(:ok)
      |> render(:initiated,
        agent: updated_agent,
        kyc_reference: kyc_reference,
        message: "KYC verification initiated. Your documents are being verified."
      )
    end
  end

  @doc """
  Returns the current KYC status for the agent.

  ## Response

      {
        "success": true,
        "data": {
          "kyc_status": "pending",
          "kyc_status_display": "Pending Verification",
          "agent_status": "kyc_submitted",
          "can_sell_policies": false,
          "submitted_at": "2024-01-15T10:30:00Z",
          "verified_at": null,
          "id_type": "national_id",
          "next_steps": "Your documents are being verified..."
        }
      }
  """
  def status(conn, _params) do
    agent = conn.assigns.current_agent

    conn
    |> put_status(:ok)
    |> render(:status, agent: agent)
  end

  # =============================================================================
  # Private Helpers
  # =============================================================================

  defp validate_can_submit_kyc(agent) do
    cond do
      agent.kyc_status == :verified ->
        {:error, :already_verified, "Your KYC has already been verified."}

      agent.kyc_status == :pending ->
        {:error, :kyc_pending, "Your KYC verification is already in progress."}

      agent.status == :suspended ->
        {:error, :agent_suspended, "Your account is suspended. Please contact support."}

      true ->
        :ok
    end
  end

  defp validate_id_type(nil) do
    {:error, :bad_request, "ID type is required. Valid types: #{Enum.join(@valid_id_types, ", ")}"}
  end

  defp validate_id_type(id_type) when is_binary(id_type) do
    if id_type in @valid_id_types do
      {:ok, id_type}
    else
      {:error, :bad_request, "Invalid ID type. Valid types: #{Enum.join(@valid_id_types, ", ")}"}
    end
  end

  defp validate_id_number(nil) do
    {:error, :bad_request, "ID number is required."}
  end

  defp validate_id_number(id_number) when is_binary(id_number) do
    trimmed = String.trim(id_number)

    if String.length(trimmed) >= 5 do
      {:ok, trimmed}
    else
      {:error, :bad_request, "ID number must be at least 5 characters."}
    end
  end

  defp generate_kyc_reference do
    timestamp = DateTime.utc_now() |> DateTime.to_unix()
    random = :crypto.strong_rand_bytes(8) |> Base.url_encode64(padding: false)
    "KYC_#{timestamp}_#{random}"
  end

  defp build_kyc_attrs(id_type, id_number, kyc_reference, params) do
    base_attrs = %{
      id_type: id_type,
      id_number: id_number,
      kyc_reference: kyc_reference
    }

    # Add optional selfie reference from Smile Identity if provided
    if selfie_ref = params["selfie_reference"] do
      Map.put(base_attrs, :kyc_data, %{
        "selfie_reference" => selfie_ref,
        "submission_source" => "mobile_app",
        "submitted_via_api" => true
      })
    else
      Map.put(base_attrs, :kyc_data, %{
        "submission_source" => "mobile_app",
        "submitted_via_api" => true
      })
    end
  end

  # Submits KYC verification to Smile Identity asynchronously.
  # This is a fire-and-forget operation - the webhook will update the agent's status.
  # We log failures but don't fail the user request since their local status is already updated.
  defp submit_to_smile_identity(agent, id_type, id_number, kyc_reference, params) do
    # Determine country from broker or default to Ghana
    country = get_country_code(agent)

    # Build the ID info map for Smile Identity
    id_info = %{
      id_type: id_type,
      id_number: id_number,
      country: country,
      first_name: agent.first_name,
      last_name: agent.last_name
    }

    # Add optional fields if available
    id_info =
      id_info
      |> maybe_add_field(:dob, params["date_of_birth"])
      |> maybe_add_field(:phone_number, agent.phone)
      |> maybe_add_field(:email, agent.email)

    # Determine if we should use enhanced KYC (with biometrics) or basic KYC
    selfie_ref = params["selfie_reference"]

    result =
      if selfie_ref do
        # Enhanced KYC with selfie/biometrics (Job Type 5)
        images = [%{image_type_id: 0, image: selfie_ref}]
        SmileIdentity.submit_enhanced_kyc(agent.id, kyc_reference, id_info, images)
      else
        # Basic KYC with ID only (Job Type 1)
        SmileIdentity.submit_basic_kyc(agent.id, kyc_reference, id_info)
      end

    case result do
      {:ok, response} ->
        Logger.info(
          "KYC submission successful for agent #{agent.id}: " <>
            "job_id=#{response[:smile_job_id]}, reference=#{kyc_reference}"
        )

        :ok

      {:error, reason} ->
        # Log the error but don't fail - webhook will handle retries or manual review
        Logger.error(
          "KYC submission failed for agent #{agent.id}: #{inspect(reason)}. " <>
            "Reference: #{kyc_reference}. Manual follow-up may be required."
        )

        # Optionally: Enqueue a retry job
        # KYCRetryWorker.enqueue(agent.id, kyc_reference, id_info)

        :error
    end
  end

  # Determines the country code based on the agent's broker or defaults to Ghana
  defp get_country_code(agent) do
    cond do
      # Check broker's preferred currency to determine country
      agent.broker && agent.broker.preferred_currency == "NGN" -> "NG"
      agent.broker && agent.broker.preferred_currency == "GHS" -> "GH"
      # Check ID type for Nigerian-specific types
      true -> "GH"  # Default to Ghana
    end
  end

  defp maybe_add_field(map, _key, nil), do: map
  defp maybe_add_field(map, _key, ""), do: map
  defp maybe_add_field(map, key, value), do: Map.put(map, key, value)
end
