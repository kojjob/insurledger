defmodule InsurLedger.P2P.Support do
  @moduledoc """
  Placeholder hooks for P2P operations.

  These functions are called by the P2P context at key points in the transfer flow.
  Replace with real implementations when the corresponding modules exist.

  ## Hook Points

  - `verify_pin/2` - Called during transfer confirmation
  - `commit_ledger_transfer/1` - Called to create ledger entries
  - `check_daily_limit/2` - Called to enforce transfer limits
  - `notify_recipient/1` - Called after successful transfer
  """

  alias InsurLedger.P2P.P2PTransferIntent
  alias InsurLedger.P2P.P2PProfile
  alias InsurLedger.Repo

  require Logger

  @doc """
  Verifies the user's PIN.

  TODO: Integrate with actual PIN verification when Users module exists.
  """
  @spec verify_pin(String.t(), String.t()) :: :ok | {:error, :invalid_pin}
  def verify_pin(user_id, pin) do
    Logger.debug("[P2P.Support] verify_pin called for user #{user_id}")
    # Placeholder: accept any 4-digit PIN in dev
    if String.match?(pin, ~r/^\d{4}$/) do
      :ok
    else
      {:error, :invalid_pin}
    end
  end

  @doc """
  Creates ledger entries for the transfer.

  TODO: Integrate with actual Ledger module when it exists.

  Returns `{:ok, ledger_tx_id}` or `{:error, reason}`.
  """
  @spec commit_ledger_transfer(P2PTransferIntent.t()) ::
          {:ok, String.t()} | {:error, atom()}
  def commit_ledger_transfer(%P2PTransferIntent{} = intent) do
    Logger.debug(
      "[P2P.Support] commit_ledger_transfer called: " <>
        "#{intent.from_user_id} -> #{intent.to_user_id}, #{intent.amount_cents} #{intent.currency}"
    )

    # Placeholder: return a fake transaction ID
    {:ok, Ecto.UUID.generate()}
  end

  @doc """
  Checks if the user has exceeded their daily transfer limit.

  TODO: Integrate with actual limit checking when DailyLimit/Risk module exists.
  """
  @spec check_daily_limit(String.t(), integer()) :: :ok | {:error, :daily_limit_exceeded}
  def check_daily_limit(user_id, amount_cents) do
    Logger.debug(
      "[P2P.Support] check_daily_limit called for user #{user_id}, amount #{amount_cents}"
    )

    # Placeholder: allow all transfers under 1,000,000 pesewas (10,000 GHS)
    if amount_cents <= 1_000_000_00 do
      :ok
    else
      {:error, :daily_limit_exceeded}
    end
  end

  @doc """
  Sends a notification to the recipient about the incoming transfer.

  TODO: Integrate with actual notification system.
  """
  @spec notify_recipient(P2PTransferIntent.t()) :: :ok
  def notify_recipient(%P2PTransferIntent{} = intent) do
    Logger.info(
      "[P2P.Support] notify_recipient: " <>
        "User #{intent.to_user_id} received #{intent.amount_cents} #{intent.currency} " <>
        "from #{intent.from_user_id}"
    )

    :ok
  end

  @doc """
  Gets user information by ID.

  Checks P2P profile existence first (for P2P-specific validation),
  then falls back to Accounts module for full user verification.
  """
  @spec get_user(String.t()) :: {:ok, map()} | {:error, :not_found}
  def get_user(user_id) when is_binary(user_id) do
    Logger.debug("[P2P.Support] get_user called for #{user_id}")

    # First check if user has a P2P profile (sufficient for P2P operations)
    case Repo.get_by(P2PProfile, user_id: user_id) do
      %P2PProfile{} = profile ->
        # User has P2P profile, consider them active for P2P
        {:ok, %{id: profile.user_id, active: true}}

      nil ->
        # Fall back to Accounts module for users without P2P profile
        case InsurLedger.Accounts.get_user(user_id) do
          nil -> {:error, :not_found}
          user -> {:ok, %{id: user.id, active: user.status == :active}}
        end
    end
  end

  @doc """
  Validates that a user can send transfers.

  TODO: Integrate with actual user status/KYC checking.
  """
  @spec validate_sender(String.t()) :: :ok | {:error, atom()}
  def validate_sender(user_id) do
    case get_user(user_id) do
      {:ok, %{active: true}} -> :ok
      {:ok, %{active: false}} -> {:error, :sender_inactive}
      {:error, :not_found} -> {:error, :sender_not_found}
    end
  end

  @doc """
  Validates that a user can receive transfers.

  TODO: Integrate with actual user status checking.
  """
  @spec validate_recipient(String.t()) :: :ok | {:error, atom()}
  def validate_recipient(user_id) do
    case get_user(user_id) do
      {:ok, %{active: true}} -> :ok
      {:ok, %{active: false}} -> {:error, :recipient_inactive}
      {:error, :not_found} -> {:error, :recipient_not_found}
    end
  end
end
