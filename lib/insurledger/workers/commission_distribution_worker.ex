defmodule InsurLedger.Workers.CommissionDistributionWorker do
  @moduledoc """
  Background worker for distributing commissions after a successful payment.

  This worker is triggered when a payment is marked as successful via webhook.
  It creates commission records for the agent, broker, and platform, then
  credits those commissions to their respective ledger accounts.

  ## Flow
  1. Receive payment_id from job args
  2. Verify payment is successful
  3. Create commission records (agent, broker, platform)
  4. Credit each commission to recipient's ledger account
  5. Update commission records with ledger entry IDs

  ## Idempotency
  The worker is idempotent - if commissions already exist for the payment,
  it will skip creation and proceed to credit any uncredited commissions.

  ## Error Handling
  - Payment not found: Job fails and retries
  - Payment not successful: Job completes (no action needed)
  - Ledger account not found: Commission skipped, logged as warning
  - Partial failure: Credits what it can, reports failures
  """

  use Oban.Worker,
    queue: :commissions,
    max_attempts: 5,
    priority: 2

  alias InsurLedger.Insurance.{Commissions, PolicyPayments}
  alias InsurLedger.Ledger
  alias InsurLedger.Repo

  require Logger

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"payment_id" => payment_id}}) do
    Logger.info("Starting commission distribution for payment: #{payment_id}")

    with {:ok, payment} <- get_payment(payment_id),
         :ok <- verify_payment_successful(payment),
         {:ok, commissions} <- get_or_create_commissions(payment),
         {:ok, results} <- distribute_commissions(commissions, payment) do
      log_distribution_results(payment_id, results)
      :ok
    else
      {:error, :not_found} ->
        Logger.error("Payment not found: #{payment_id}")
        {:error, :payment_not_found}

      {:error, :payment_not_successful} ->
        Logger.info("Payment #{payment_id} is not successful, skipping commission distribution")
        :ok

      {:error, :already_distributed} ->
        Logger.info("Commissions already distributed for payment: #{payment_id}")
        :ok

      {:error, reason} ->
        Logger.error("Commission distribution failed for #{payment_id}: #{inspect(reason)}")
        {:error, reason}
    end
  end

  # ============================================================================
  # Public API
  # ============================================================================

  @doc """
  Enqueues a commission distribution job for the given payment ID.
  """
  def enqueue(payment_id) when is_binary(payment_id) do
    %{payment_id: payment_id}
    |> new()
    |> Oban.insert()
  end

  @doc """
  Enqueues a commission distribution job with a delay (in seconds).
  """
  def enqueue_in(payment_id, delay_seconds) when is_binary(payment_id) and is_integer(delay_seconds) do
    %{payment_id: payment_id}
    |> new(schedule_in: delay_seconds)
    |> Oban.insert()
  end

  # ============================================================================
  # Private Functions
  # ============================================================================

  defp get_payment(payment_id) do
    case PolicyPayments.get_payment(payment_id) do
      {:ok, payment} -> {:ok, payment}
      {:error, :not_found} -> {:error, :not_found}
    end
  end

  defp verify_payment_successful(payment) do
    if payment.status == :success do
      :ok
    else
      {:error, :payment_not_successful}
    end
  end

  defp get_or_create_commissions(payment) do
    # Check if commissions already exist for this payment
    existing = Commissions.list_commissions_for_payment(payment.id)

    if Enum.empty?(existing) do
      Commissions.create_commissions_for_payment(payment)
    else
      # Check if all are already credited
      if Enum.all?(existing, &(&1.status == :credited)) do
        {:error, :already_distributed}
      else
        {:ok, existing}
      end
    end
  end

  defp distribute_commissions(commissions, payment) do
    # Preload relationships needed for distribution
    payment = Repo.preload(payment, [policy: [:agent, :broker]])
    policy = payment.policy

    results =
      Enum.map(commissions, fn commission ->
        case commission.status do
          :pending -> credit_commission(commission, policy)
          :credited -> {:ok, :already_credited}
          status -> {:skipped, status}
        end
      end)

    {:ok, Enum.zip(commissions, results)}
  end

  defp credit_commission(commission, policy) do
    with {:ok, account} <- get_recipient_account(commission, policy),
         {:ok, entry} <- credit_ledger_account(account, commission),
         {:ok, updated_commission} <- Commissions.credit_commission(commission, entry.id) do
      Logger.info(
        "Credited commission #{commission.id} (#{commission.recipient_type}): " <>
          "#{commission.amount} #{commission.currency} -> account #{account.id}"
      )

      {:ok, updated_commission}
    else
      {:error, :no_commission_account} ->
        Logger.warning(
          "No commission account for #{commission.recipient_type} #{commission.recipient_id}, " <>
            "skipping commission #{commission.id}"
        )

        {:skipped, :no_commission_account}

      {:error, reason} ->
        Logger.error(
          "Failed to credit commission #{commission.id}: #{inspect(reason)}"
        )

        {:error, reason}
    end
  end

  defp get_recipient_account(commission, policy) do
    case commission.recipient_type do
      :agent ->
        get_agent_account(policy.agent)

      :broker ->
        get_broker_account(policy.broker)

      :platform ->
        get_platform_account()
    end
  end

  defp get_agent_account(nil), do: {:error, :no_commission_account}

  defp get_agent_account(agent) do
    if agent.commission_account_id do
      {:ok, Ledger.get_account!(agent.commission_account_id)}
    else
      {:error, :no_commission_account}
    end
  end

  defp get_broker_account(nil), do: {:error, :no_commission_account}

  defp get_broker_account(broker) do
    if broker.commission_account_id do
      {:ok, Ledger.get_account!(broker.commission_account_id)}
    else
      {:error, :no_commission_account}
    end
  end

  defp get_platform_account do
    # Platform account is configured in application environment
    case Application.get_env(:insurledger, :platform_ledger_account_id) do
      nil ->
        # If no platform account configured, skip platform commissions
        # They're still recorded but not credited to any ledger account
        {:error, :no_commission_account}

      account_id ->
        {:ok, Ledger.get_account!(account_id)}
    end
  end

  defp credit_ledger_account(account, commission) do
    # Use commission.id directly as transaction_id (it's already a UUID)
    # This provides unique identification and links the ledger entry to the commission
    description = build_credit_description(commission)

    Ledger.credit(account, commission.amount, commission.id, description)
  end

  defp build_credit_description(commission) do
    "Commission from policy payment #{commission.policy_payment_id} " <>
      "(#{commission.recipient_type}, #{commission.rate}%)"
  end

  defp log_distribution_results(payment_id, results) do
    success_count =
      Enum.count(results, fn {_, result} ->
        match?({:ok, _}, result)
      end)

    skipped_count =
      Enum.count(results, fn {_, result} ->
        match?({:skipped, _}, result)
      end)

    error_count =
      Enum.count(results, fn {_, result} ->
        match?({:error, _}, result)
      end)

    Logger.info(
      "Commission distribution for payment #{payment_id}: " <>
        "#{success_count} credited, #{skipped_count} skipped, #{error_count} failed"
    )

    if error_count > 0 do
      Logger.warning("Some commissions failed to credit for payment #{payment_id}")
    end
  end
end
