defmodule InsurLedgerWeb.Webhooks.SmileIdentityController do
  @moduledoc """
  Handles Smile Identity webhook events for KYC verification processing.

  Smile Identity sends webhooks for various KYC events including:
  - id_verification.completed: KYC verification finished (may be approved or rejected)
  - aml_check.completed: AML screening completed
  - document_verification.completed: Document verification finished
  - biometric_verification.completed: Biometric check finished

  Security:
  - All webhooks are verified using signature validation
  - Invalid signatures are rejected with 401
  - Webhook events are idempotent - duplicate processing returns 200 OK

  KYC Status Flow:
  - pending → verified: Agent becomes active, can sell policies
  - pending → failed: Agent must resubmit KYC documents
  - pending → manual_review: Requires compliance team review
  """

  use InsurLedgerWeb, :controller

  alias InsurLedger.Adapters.SmileIdentity
  alias InsurLedger.Insurance.Agents
  alias InsurLedger.Insurance.Agent

  require Logger

  @doc """
  Handles incoming Smile Identity webhook events.

  Verifies the webhook signature, parses the event, and routes
  to the appropriate handler based on event type.

  Always returns 200 OK after successful signature verification
  to prevent Smile Identity from retrying.
  """
  def handle(conn, _params) do
    with {:ok, raw_body} <- get_raw_body(conn),
         signature <- get_signature(conn),
         {:ok, event} <- SmileIdentity.parse_webhook(raw_body, signature) do
      # Process the event
      result = process_event(event)
      log_event_result(event, result)

      # Always return 200 to acknowledge receipt
      conn
      |> put_status(:ok)
      |> json(%{success: true, message: "Webhook received"})
    else
      {:error, :missing_body} ->
        Logger.warning("Smile Identity webhook: Missing request body")

        conn
        |> put_status(:bad_request)
        |> json(%{success: false, error: "Missing request body"})

      {:error, :invalid_signature} ->
        Logger.warning("Smile Identity webhook: Invalid signature")

        conn
        |> put_status(:unauthorized)
        |> json(%{success: false, error: "Invalid signature"})

      {:error, :invalid_json} ->
        Logger.warning("Smile Identity webhook: Invalid JSON payload")

        conn
        |> put_status(:bad_request)
        |> json(%{success: false, error: "Invalid JSON"})

      {:error, reason} ->
        Logger.error("Smile Identity webhook: Unexpected error - #{inspect(reason)}")

        conn
        |> put_status(:internal_server_error)
        |> json(%{success: false, error: "Internal error"})
    end
  end

  # ============================================================================
  # Event Processing
  # ============================================================================

  defp process_event(%{event_type: "id_verification.completed", result: result, data: data}) do
    Logger.info("Processing id_verification.completed for user_id: #{data[:user_id]}")
    process_kyc_result(data, result)
  end

  defp process_event(%{event_type: "biometric_verification.completed", result: result, data: data}) do
    Logger.info("Processing biometric_verification.completed for user_id: #{data[:user_id]}")
    process_kyc_result(data, result)
  end

  defp process_event(%{event_type: "document_verification.completed", result: result, data: data}) do
    Logger.info("Processing document_verification.completed for user_id: #{data[:user_id]}")
    process_kyc_result(data, result)
  end

  defp process_event(%{event_type: "aml_check.completed", result: result, data: data}) do
    Logger.info("Processing aml_check.completed for user_id: #{data[:user_id]}")
    # AML checks typically don't change KYC status directly
    # but we store the results for compliance
    case find_agent_by_webhook_data(data) do
      {:ok, agent} ->
        aml_data = %{
          "aml_check" => %{
            "result" => result,
            "completed_at" => DateTime.utc_now() |> DateTime.to_iso8601(),
            "details" => data
          }
        }

        case Agents.update_agent(agent, %{kyc_data: Map.merge(agent.kyc_data || %{}, aml_data)}) do
          {:ok, _updated_agent} ->
            {:ok, :aml_recorded}

          {:error, changeset} ->
            Logger.error("Failed to record AML check: #{inspect(changeset.errors)}")
            {:error, :aml_update_failed}
        end

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp process_event(%{event_type: event_type}) do
    Logger.debug("Ignoring unhandled Smile Identity event type: #{event_type}")
    {:ok, :ignored}
  end

  defp process_event(_event) do
    Logger.debug("Received unstructured Smile Identity event")
    {:ok, :ignored}
  end

  # ============================================================================
  # KYC Result Processing
  # ============================================================================

  defp process_kyc_result(data, result) when result in [:verified, :approved, "verified", "approved"] do
    case find_agent_by_webhook_data(data) do
      {:ok, agent} ->
        kyc_data = build_kyc_data(data, :verified)

        case Agents.process_kyc_result(agent, :verified, kyc_data) do
          {:ok, updated_agent} ->
            Logger.info("Agent #{updated_agent.id} KYC verified, status: #{updated_agent.status}")
            broadcast_kyc_update(updated_agent, :verified)
            {:ok, :verified}

          {:error, changeset} ->
            Logger.error("Failed to verify agent KYC: #{inspect(changeset.errors)}")
            {:error, :update_failed}
        end

      {:error, :not_found} ->
        Logger.warning("Agent not found for KYC verification webhook")
        {:error, :agent_not_found}

      {:error, :already_verified} ->
        Logger.info("Agent KYC already verified, skipping duplicate webhook")
        {:ok, :already_verified}
    end
  end

  defp process_kyc_result(data, result) when result in [:failed, :rejected, "failed", "rejected"] do
    case find_agent_by_webhook_data(data) do
      {:ok, agent} ->
        failure_reason = extract_failure_reason(data)
        kyc_data = build_kyc_data(data, :failed) |> Map.put("failure_reason", failure_reason)

        case Agents.process_kyc_result(agent, :failed, kyc_data) do
          {:ok, updated_agent} ->
            Logger.info("Agent #{updated_agent.id} KYC failed: #{failure_reason}")
            broadcast_kyc_update(updated_agent, :failed)
            {:ok, :failed}

          {:error, changeset} ->
            Logger.error("Failed to update agent KYC failure: #{inspect(changeset.errors)}")
            {:error, :update_failed}
        end

      {:error, :not_found} ->
        Logger.warning("Agent not found for KYC failure webhook")
        {:error, :agent_not_found}

      {:error, :already_verified} ->
        Logger.warning("Received failure webhook for already verified agent")
        {:ok, :already_verified}
    end
  end

  defp process_kyc_result(data, result) when result in [:pending_review, :manual_review, "pending_review", "manual_review"] do
    case find_agent_by_webhook_data(data) do
      {:ok, agent} ->
        kyc_data = build_kyc_data(data, :manual_review)

        case Agents.process_kyc_result(agent, :manual_review, kyc_data) do
          {:ok, updated_agent} ->
            Logger.info("Agent #{updated_agent.id} KYC requires manual review")
            broadcast_kyc_update(updated_agent, :manual_review)
            notify_compliance_team(updated_agent)
            {:ok, :manual_review}

          {:error, changeset} ->
            Logger.error("Failed to update agent KYC manual review: #{inspect(changeset.errors)}")
            {:error, :update_failed}
        end

      {:error, :not_found} ->
        Logger.warning("Agent not found for KYC manual review webhook")
        {:error, :agent_not_found}

      {:error, :already_verified} ->
        Logger.info("Received manual review webhook for already verified agent")
        {:ok, :already_verified}
    end
  end

  defp process_kyc_result(data, result) do
    Logger.warning("Unknown KYC result: #{inspect(result)} for data: #{inspect(data)}")
    {:error, :unknown_result}
  end

  # ============================================================================
  # Agent Lookup
  # ============================================================================

  defp find_agent_by_webhook_data(data) do
    # Smile Identity uses our user_id (agent_id) and job_id (kyc_reference)
    # to identify which verification this webhook is for
    user_id = data[:user_id] || data["user_id"]
    job_id = data[:job_id] || data["job_id"]

    cond do
      user_id ->
        find_agent_by_id(user_id)

      job_id ->
        find_agent_by_kyc_reference(job_id)

      true ->
        Logger.warning("No user_id or job_id in webhook data: #{inspect(data)}")
        {:error, :not_found}
    end
  end

  defp find_agent_by_id(agent_id) do
    case Agents.get_agent(agent_id) do
      nil ->
        {:error, :not_found}

      %Agent{kyc_status: :verified} = _agent ->
        {:error, :already_verified}

      agent ->
        {:ok, agent}
    end
  end

  defp find_agent_by_kyc_reference(kyc_reference) do
    case Agents.get_agent_by_kyc_reference(kyc_reference) do
      nil ->
        {:error, :not_found}

      %Agent{kyc_status: :verified} = _agent ->
        {:error, :already_verified}

      agent ->
        {:ok, agent}
    end
  end

  # ============================================================================
  # Helper Functions
  # ============================================================================

  defp get_raw_body(conn) do
    case conn.assigns[:raw_body] do
      nil -> {:error, :missing_body}
      "" -> {:error, :missing_body}
      body -> {:ok, body}
    end
  end

  defp get_signature(conn) do
    case get_req_header(conn, "x-smile-signature") do
      [signature | _] when byte_size(signature) > 0 ->
        signature

      _ ->
        # Signature is optional in sandbox mode
        nil
    end
  end

  defp build_kyc_data(data, result) do
    %{
      "smile_identity_result" => Atom.to_string(result),
      "result_code" => data[:result_code] || data["ResultCode"],
      "result_text" => data[:result_text] || data["ResultText"],
      "actions" => data[:actions] || data["Actions"],
      "timestamp" => DateTime.utc_now() |> DateTime.to_iso8601(),
      "source_sdk" => data[:source_sdk] || data["source_sdk"],
      "source_sdk_version" => data[:source_sdk_version] || data["source_sdk_version"]
    }
  end

  defp extract_failure_reason(data) do
    cond do
      data[:result_text] ->
        data[:result_text]

      data["ResultText"] ->
        data["ResultText"]

      data[:actions] && is_map(data[:actions]) ->
        data[:actions]
        |> Enum.filter(fn {_k, v} -> v in ["Reject", "Not Verified"] end)
        |> Enum.map(fn {k, _v} -> k end)
        |> Enum.join(", ")
        |> case do
          "" -> "Verification failed"
          reasons -> "Failed checks: #{reasons}"
        end

      true ->
        "KYC verification failed"
    end
  end

  defp broadcast_kyc_update(agent, status) do
    # Broadcast to the agent's broker (if they have one)
    if agent.broker_id do
      Phoenix.PubSub.broadcast(
        InsurLedger.PubSub,
        "broker:#{agent.broker_id}:agents",
        {:agent_kyc_updated, %{
          agent_id: agent.id,
          kyc_status: status,
          agent_status: agent.status
        }}
      )
    end

    # Broadcast to the agent directly (for mobile app updates)
    Phoenix.PubSub.broadcast(
      InsurLedger.PubSub,
      "agent:#{agent.id}:kyc",
      {:kyc_status_updated, %{
        status: status,
        agent_status: agent.status
      }}
    )
  end

  defp notify_compliance_team(agent) do
    # In a production system, this would:
    # - Send an email to the compliance team
    # - Create a review task in the admin system
    # - Potentially send a Slack notification
    Logger.info(
      "COMPLIANCE REVIEW REQUIRED: Agent #{agent.id} (#{agent.first_name} #{agent.last_name}) " <>
      "requires manual KYC review. Email: #{agent.email}, Phone: #{agent.phone}"
    )

    # Could enqueue a job to send notifications
    # ComplianceNotificationWorker.enqueue(agent.id)
  end

  defp log_event_result(event, result) do
    event_type = Map.get(event, :event_type, "unknown")

    case result do
      {:ok, status} ->
        Logger.info("Smile Identity webhook #{event_type} processed: #{status}")

      {:error, reason} ->
        Logger.error("Smile Identity webhook #{event_type} failed: #{reason}")
    end
  end
end
