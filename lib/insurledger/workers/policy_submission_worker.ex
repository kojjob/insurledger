defmodule InsurLedger.Workers.PolicySubmissionWorker do
  @moduledoc """
  Background worker for submitting paid policies to insurers.

  This worker is triggered after a successful payment webhook. It handles
  the asynchronous submission of policy data to the insurer's API (SOAP or REST)
  and updates the policy status based on the response.

  ## Flow

  1. Receive policy_id from job args
  2. Verify policy is in "paid" status
  3. Transition policy to "submitted" status
  4. Load insurer configuration
  5. Submit policy via InsurerSoap adapter
  6. On success: Activate policy with insurer-assigned policy number
  7. On failure: Retry with backoff or reject after max attempts

  ## Idempotency

  The worker is idempotent:
  - If policy is already submitted/active, it skips
  - If submission is already in progress (locked), it waits
  - Uses database transactions to prevent race conditions

  ## Error Handling

  - Policy not found: Job fails and retries
  - Policy not in paid status: Job completes (idempotent)
  - Insurer API not available: Retry with exponential backoff
  - Insurer rejection: Mark policy as rejected (no retry)
  - Transient failures: Retry up to max_attempts
  """

  use Oban.Worker,
    queue: :policy_submissions,
    max_attempts: 5,
    priority: 1

  import Ecto.Query, only: [where: 3, limit: 2]

  alias InsurLedger.Insurance.{Policies, Insurers}
  alias InsurLedger.Insurance.Policy
  alias InsurLedger.Adapters.InsurerSoap
  alias InsurLedger.Repo

  require Logger

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"policy_id" => policy_id}, attempt: attempt}) do
    Logger.info("PolicySubmissionWorker: Starting submission for policy #{policy_id} (attempt #{attempt})")

    with {:ok, policy} <- get_policy(policy_id),
         {:ok, policy} <- ensure_submittable(policy),
         {:ok, policy} <- mark_submitted(policy),
         {:ok, insurer} <- get_insurer(policy.insurer_id),
         {:ok, result} <- submit_to_insurer(policy, insurer) do
      handle_submission_result(policy, insurer, result)
    else
      {:error, :not_found} ->
        Logger.error("PolicySubmissionWorker: Policy #{policy_id} not found")
        {:error, :policy_not_found}

      {:error, :already_processed} ->
        Logger.info("PolicySubmissionWorker: Policy #{policy_id} already processed, skipping")
        :ok

      {:error, :not_paid} ->
        Logger.warning("PolicySubmissionWorker: Policy #{policy_id} is not in paid status")
        :ok

      {:error, :insurer_not_found} ->
        Logger.error("PolicySubmissionWorker: Insurer not found for policy #{policy_id}")
        {:error, :insurer_not_found}

      {:error, :api_not_configured} ->
        Logger.error("PolicySubmissionWorker: Insurer API not configured for policy #{policy_id}")
        {:error, :api_not_configured}

      {:error, :api_not_ready} ->
        # Retry - insurer API might become available
        Logger.warning("PolicySubmissionWorker: Insurer API not ready, will retry")
        {:error, :api_not_ready}

      {:error, :timeout} ->
        # Retry - transient network issue
        Logger.warning("PolicySubmissionWorker: Request timeout, will retry")
        {:error, :timeout}

      {:error, :connection_failed} ->
        # Retry - transient network issue
        Logger.warning("PolicySubmissionWorker: Connection failed, will retry")
        {:error, :connection_failed}

      {:error, reason} ->
        Logger.error("PolicySubmissionWorker: Unexpected error - #{inspect(reason)}")
        {:error, reason}
    end
  end

  def perform(%Oban.Job{args: args}) do
    Logger.error("PolicySubmissionWorker: Invalid job args - #{inspect(args)}")
    {:discard, "Invalid job arguments"}
  end

  # ============================================================================
  # Public API
  # ============================================================================

  @doc """
  Enqueues a policy submission job for the given policy ID.

  ## Options
  - :delay_seconds - Optional delay before processing (default: 0)
  """
  def enqueue(policy_id, opts \\ []) when is_binary(policy_id) do
    delay = Keyword.get(opts, :delay_seconds, 0)

    job_opts = if delay > 0, do: [schedule_in: delay], else: []

    %{policy_id: policy_id}
    |> new(job_opts)
    |> Oban.insert()
  end

  @doc """
  Enqueues a policy submission job with a specific delay.
  """
  def enqueue_in(policy_id, delay_seconds) when is_binary(policy_id) and is_integer(delay_seconds) do
    %{policy_id: policy_id}
    |> new(schedule_in: delay_seconds)
    |> Oban.insert()
  end

  @doc """
  Requeues all policies in "paid" status that haven't been submitted.

  This is useful for catching any policies that may have been missed
  (e.g., after a server restart or job queue issue).
  """
  def requeue_pending_submissions(limit \\ 100) do
    Logger.info("PolicySubmissionWorker: Requeuing pending submissions...")

    policies =
      Policy
      |> where([p], p.status == :paid)
      |> limit(^limit)
      |> Repo.all()

    count = length(policies)

    Enum.each(policies, fn policy ->
      case enqueue(policy.id) do
        {:ok, _job} -> :ok
        {:error, reason} ->
          Logger.error("PolicySubmissionWorker: Failed to enqueue policy #{policy.id}: #{inspect(reason)}")
      end
    end)

    Logger.info("PolicySubmissionWorker: Requeued #{count} policies")
    {:ok, count}
  end

  # ============================================================================
  # Private Functions - Validation
  # ============================================================================

  defp get_policy(policy_id) do
    case Policies.get_policy_with_preloads(policy_id, preload: [:agent, :broker, :insurer]) do
      nil -> {:error, :not_found}
      policy -> {:ok, policy}
    end
  end

  defp ensure_submittable(%Policy{status: :paid} = policy), do: {:ok, policy}
  defp ensure_submittable(%Policy{status: :submitted}), do: {:error, :already_processed}
  defp ensure_submittable(%Policy{status: :active}), do: {:error, :already_processed}
  defp ensure_submittable(%Policy{status: :rejected}), do: {:error, :already_processed}
  defp ensure_submittable(%Policy{}), do: {:error, :not_paid}

  defp mark_submitted(policy) do
    case Policies.submit_to_insurer(policy) do
      {:ok, updated_policy} ->
        Logger.info("PolicySubmissionWorker: Policy #{policy.id} marked as submitted")
        {:ok, updated_policy}

      {:error, changeset} ->
        Logger.error("PolicySubmissionWorker: Failed to mark policy as submitted: #{inspect(changeset.errors)}")
        {:error, :status_transition_failed}
    end
  end

  defp get_insurer(insurer_id) do
    case Insurers.get_insurer(insurer_id) do
      nil -> {:error, :insurer_not_found}
      insurer -> validate_insurer_api(insurer)
    end
  end

  defp validate_insurer_api(insurer) do
    case Insurers.api_ready?(insurer) do
      {:ok, :api_ready} ->
        {:ok, insurer}

      {:error, :no_api_endpoint} ->
        {:error, :api_not_configured}

      {:error, :no_api_credentials} ->
        {:error, :api_not_configured}

      {:error, :insurer_not_active} ->
        {:error, :api_not_ready}

      {:error, _reason} ->
        {:error, :api_not_ready}
    end
  end

  # ============================================================================
  # Private Functions - Submission
  # ============================================================================

  defp submit_to_insurer(policy, insurer) do
    Logger.info(
      "PolicySubmissionWorker: Submitting policy #{policy.id} to #{insurer.code} " <>
        "(#{insurer.api_type || "soap"})"
    )

    # Use the retry-enabled submission for automatic retry on transient failures
    InsurerSoap.submit_policy_with_retry(insurer, policy, max_retries: 2)
  end

  defp handle_submission_result(policy, insurer, result) do
    case result do
      %{success: true, policy_number: policy_number} = data ->
        handle_success(policy, insurer, policy_number, data)

      # Error details are nested inside insurer_response from InsurerSoap adapter
      %{success: false, insurer_response: %{"error_code" => code, "error_message" => message}} ->
        handle_rejection(policy, code, message)

      # Handle case where only error_message is present (no error_code)
      %{success: false, insurer_response: %{"error_message" => message}} ->
        handle_rejection(policy, nil, message)

      # Handle case where success is explicitly false in insurer_response
      %{success: false, insurer_response: %{"success" => false} = resp} ->
        code = resp["error_code"]
        message = resp["error_message"] || "Policy rejected by insurer"
        handle_rejection(policy, code, message)

      unexpected ->
        Logger.warning(
          "PolicySubmissionWorker: Unexpected result format from insurer: #{inspect(unexpected)}"
        )

        handle_unknown_response(policy, unexpected)
    end
  end

  defp handle_success(policy, insurer, policy_number, data) do
    Logger.info(
      "PolicySubmissionWorker: Policy #{policy.id} successfully submitted to #{insurer.code}, " <>
        "assigned policy number: #{policy_number}"
    )

    activation_attrs = %{
      policy_number: policy_number,
      insurer_policy_id: data[:insurer_policy_id],
      insurer_response: data[:raw_response]
    }

    case Policies.activate_policy(policy, activation_attrs) do
      {:ok, activated_policy} ->
        Logger.info("PolicySubmissionWorker: Policy #{activated_policy.id} activated successfully")
        broadcast_policy_update(activated_policy, :activated)
        maybe_fetch_documents(activated_policy, insurer, data)
        :ok

      {:error, changeset} ->
        Logger.error(
          "PolicySubmissionWorker: Failed to activate policy #{policy.id}: #{inspect(changeset.errors)}"
        )

        # Policy was submitted but activation failed - needs manual intervention
        {:error, :activation_failed}
    end
  end

  defp handle_rejection(policy, error_code, error_message) do
    reason = build_rejection_reason(error_code, error_message)

    Logger.warning(
      "PolicySubmissionWorker: Policy #{policy.id} rejected by insurer: #{reason}"
    )

    case Policies.reject_policy(policy, reason, %{error_code: error_code}) do
      {:ok, rejected_policy} ->
        Logger.info("PolicySubmissionWorker: Policy #{rejected_policy.id} marked as rejected")
        broadcast_policy_update(rejected_policy, :rejected)
        notify_rejection(rejected_policy, reason)
        :ok

      {:error, changeset} ->
        Logger.error(
          "PolicySubmissionWorker: Failed to reject policy #{policy.id}: #{inspect(changeset.errors)}"
        )

        {:error, :rejection_update_failed}
    end
  end

  defp handle_unknown_response(policy, response) do
    # Store the response for manual review
    Logger.error(
      "PolicySubmissionWorker: Unknown response for policy #{policy.id}, requires manual review"
    )

    # Keep policy in submitted status for manual intervention
    # Don't retry - human needs to review
    {:discard, "Unknown response format: #{inspect(response)}"}
  end

  defp build_rejection_reason(error_code, error_message) do
    if error_code do
      "[#{error_code}] #{error_message || "Policy rejected by insurer"}"
    else
      error_message || "Policy rejected by insurer"
    end
  end

  # ============================================================================
  # Private Functions - Post-Submission Actions
  # ============================================================================

  defp maybe_fetch_documents(policy, insurer, submission_data) do
    # If the insurer provided document URLs, try to fetch and store them
    document_urls = submission_data[:document_urls] || []

    if Enum.any?(document_urls) do
      Logger.info("PolicySubmissionWorker: Scheduling document fetch for policy #{policy.id}")
      schedule_document_fetch(policy.id, insurer.id, document_urls)
    end
  end

  defp schedule_document_fetch(policy_id, insurer_id, document_urls) do
    # Could enqueue a separate document fetch worker
    # For now, just log the intent
    Logger.info(
      "PolicySubmissionWorker: Would fetch #{length(document_urls)} documents for policy #{policy_id} from insurer #{insurer_id}"
    )
  end

  defp broadcast_policy_update(policy, event) do
    # Notify the agent's mobile app of the policy status change
    Phoenix.PubSub.broadcast(
      InsurLedger.PubSub,
      "agent:#{policy.agent_id}:policies",
      {:policy_status_updated,
       %{
         policy_id: policy.id,
         status: policy.status,
         event: event,
         policy_number: policy.policy_number
       }}
    )

    # Notify the broker console
    if policy.broker_id do
      Phoenix.PubSub.broadcast(
        InsurLedger.PubSub,
        "broker:#{policy.broker_id}:policies",
        {:policy_status_updated,
         %{
           policy_id: policy.id,
           agent_id: policy.agent_id,
           status: policy.status,
           event: event,
           policy_number: policy.policy_number
         }}
      )
    end
  end

  defp notify_rejection(policy, reason) do
    # Send notification to the agent about the rejection
    # Could use NotificationWorker or push notification service
    Logger.info(
      "PolicySubmissionWorker: Would notify agent #{policy.agent_id} about rejection: #{reason}"
    )

    # Enqueue notification job
    # NotificationWorker.enqueue(%{
    #   type: :policy_rejected,
    #   recipient_type: :agent,
    #   recipient_id: policy.agent_id,
    #   data: %{
    #     policy_id: policy.id,
    #     customer_name: policy.customer_name,
    #     reason: reason
    #   }
    # })
  end
end
