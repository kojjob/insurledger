defmodule InsurLedger.Settlements do
  @moduledoc """
  Context for managing merchant settlements.

  Handles the full settlement lifecycle:
  - Bank account management
  - Settlement batch creation
  - Payout processing
  - Settlement history and statistics

  Settlement flow:
  1. Merchant adds bank account(s)
  2. System identifies unsettled completed payments
  3. Creates a settlement batch linking those payments
  4. Settlement is processed (sent to payment provider)
  5. Settlement is marked complete or failed
  """

  import Ecto.Query
  alias InsurLedger.Repo
  alias InsurLedger.Settlements.{Settlement, BankAccount}
  alias InsurLedger.MerchantConsole.MerchantPayment
  alias InsurLedger.Merchants.Merchant

  # Fee percentage for settlements (2.5%)
  @fee_percentage 0.025

  # ============================================================================
  # Bank Account Functions
  # ============================================================================

  @doc """
  Creates a new bank account for a merchant.

  The first account created becomes the primary account automatically.
  """
  def create_bank_account(%Merchant{} = merchant, attrs) do
    create_bank_account(merchant.id, attrs)
  end

  def create_bank_account(merchant_id, attrs) when is_binary(merchant_id) do
    # Check if this is the first account
    is_first = !has_bank_accounts?(merchant_id)

    %BankAccount{}
    |> BankAccount.changeset(Map.put(attrs, :merchant_id, merchant_id))
    |> maybe_set_primary(is_first)
    |> Repo.insert()
  end

  defp has_bank_accounts?(merchant_id) do
    Repo.exists?(from b in BankAccount, where: b.merchant_id == ^merchant_id)
  end

  defp maybe_set_primary(changeset, true) do
    Ecto.Changeset.put_change(changeset, :is_primary, true)
  end

  defp maybe_set_primary(changeset, false), do: changeset

  @doc """
  Lists all bank accounts for a merchant.
  """
  def list_bank_accounts(merchant_id) do
    from(b in BankAccount,
      where: b.merchant_id == ^merchant_id,
      order_by: [desc: b.is_primary, asc: b.inserted_at]
    )
    |> Repo.all()
  end

  @doc """
  Gets the primary bank account for a merchant.
  """
  def get_primary_bank_account(merchant_id) do
    query =
      from b in BankAccount,
        where: b.merchant_id == ^merchant_id and b.is_primary == true

    case Repo.one(query) do
      nil -> {:error, :no_primary_account}
      account -> {:ok, account}
    end
  end

  @doc """
  Gets a bank account by ID.
  """
  def get_bank_account!(id), do: Repo.get!(BankAccount, id)

  @doc """
  Sets a bank account as the primary account for a merchant.
  """
  def set_primary_bank_account(merchant_id, account_id) do
    Repo.transaction(fn ->
      # Unset all accounts as primary
      from(b in BankAccount,
        where: b.merchant_id == ^merchant_id
      )
      |> Repo.update_all(set: [is_primary: false])

      # Set the specified account as primary
      get_bank_account!(account_id)
      |> BankAccount.primary_changeset(true)
      |> Repo.update!()
    end)
  end

  @doc """
  Deletes a bank account.

  Cannot delete a primary account if other accounts exist.
  """
  def delete_bank_account(%BankAccount{is_primary: true, merchant_id: merchant_id} = account) do
    if length(list_bank_accounts(merchant_id)) > 1 do
      {:error, :cannot_delete_primary}
    else
      Repo.delete(account)
    end
  end

  def delete_bank_account(%BankAccount{} = account) do
    Repo.delete(account)
  end

  # ============================================================================
  # Settlement Functions
  # ============================================================================

  @doc """
  Gets the total amount available for settlement (completed payments not yet settled).
  """
  def get_settleable_amount(merchant_id) do
    query =
      from p in MerchantPayment,
        where:
          p.merchant_id == ^merchant_id and
            p.status == :completed and
            is_nil(p.settled_at),
        select: sum(p.amount)

    gross = Repo.one(query) || 0
    calculate_net_amount(gross)
  end

  @doc """
  Gets unsettled payments for a merchant.
  """
  def get_unsettled_payments(merchant_id) do
    from(p in MerchantPayment,
      where:
        p.merchant_id == ^merchant_id and
          p.status == :completed and
          is_nil(p.settled_at),
      order_by: [asc: p.completed_at]
    )
    |> Repo.all()
  end

  @doc """
  Creates a new settlement batch from all unsettled payments.
  """
  def create_settlement(merchant_id, bank_account_id) do
    unsettled = get_unsettled_payments(merchant_id)

    if Enum.empty?(unsettled) do
      {:error, :no_settleable_amount}
    else
      do_create_settlement(merchant_id, bank_account_id, unsettled)
    end
  end

  defp do_create_settlement(merchant_id, bank_account_id, payments) do
    gross_amount = Enum.reduce(payments, 0, fn p, acc -> acc + p.amount end)
    fees_amount = calculate_fees(gross_amount)
    net_amount = gross_amount - fees_amount

    # Determine period covered
    period_start =
      payments
      |> Enum.map(& &1.completed_at)
      |> Enum.min(DateTime)
      |> DateTime.truncate(:second)

    period_end = DateTime.utc_now() |> DateTime.truncate(:second)

    Repo.transaction(fn ->
      # Create the settlement record
      {:ok, settlement} =
        %Settlement{}
        |> Settlement.changeset(%{
          merchant_id: merchant_id,
          bank_account_id: bank_account_id,
          amount: net_amount,
          gross_amount: gross_amount,
          fees_amount: fees_amount,
          payment_count: length(payments),
          period_start: period_start,
          period_end: period_end
        })
        |> Repo.insert()

      # Mark all payments as settled
      Enum.each(payments, fn payment ->
        payment
        |> MerchantPayment.settle_changeset(settlement.id)
        |> Repo.update!()
      end)

      # Broadcast settlement created event
      broadcast_settlement_event(merchant_id, :settlement_created, settlement)

      settlement
    end)
  end

  @doc """
  Lists settlements for a merchant with optional filtering.
  """
  def list_settlements(merchant_id, opts \\ []) do
    query =
      from(s in Settlement,
        where: s.merchant_id == ^merchant_id,
        order_by: [desc: s.inserted_at],
        preload: [:bank_account]
      )

    query
    |> filter_by_status(opts[:status])
    |> filter_by_date_range(opts[:from], opts[:to])
    |> Repo.all()
  end

  defp filter_by_status(query, nil), do: query

  defp filter_by_status(query, status) do
    from s in query, where: s.status == ^status
  end

  defp filter_by_date_range(query, nil, _), do: query
  defp filter_by_date_range(query, _, nil), do: query

  defp filter_by_date_range(query, from_date, to_date) do
    from_datetime = DateTime.new!(from_date, ~T[00:00:00], "Etc/UTC")
    to_datetime = DateTime.new!(to_date, ~T[23:59:59], "Etc/UTC")

    from s in query,
      where: s.inserted_at >= ^from_datetime and s.inserted_at <= ^to_datetime
  end

  @doc """
  Gets a settlement by ID.
  """
  def get_settlement!(id) do
    Settlement
    |> Repo.get!(id)
    |> Repo.preload([:bank_account, :payments])
  end

  @doc """
  Marks a settlement as processing (being sent to payment provider).
  """
  def process_settlement(settlement_id) do
    settlement = get_settlement!(settlement_id)

    if settlement.status == :pending do
      settlement
      |> Settlement.process_changeset()
      |> Repo.update()
      |> tap(fn {:ok, s} -> broadcast_settlement_event(s.merchant_id, :settlement_processing, s) end)
    else
      {:error, :invalid_status}
    end
  end

  @doc """
  Marks a settlement as completed with external reference.
  """
  def complete_settlement(settlement_id, external_reference) do
    settlement = get_settlement!(settlement_id)

    if settlement.status == :processing do
      settlement
      |> Settlement.complete_changeset(external_reference)
      |> Repo.update()
      |> tap(fn {:ok, s} -> broadcast_settlement_event(s.merchant_id, :settlement_completed, s) end)
    else
      {:error, :invalid_status}
    end
  end

  @doc """
  Marks a settlement as failed with reason.
  """
  def fail_settlement(settlement_id, reason) do
    settlement = get_settlement!(settlement_id)

    if settlement.status == :processing do
      settlement
      |> Settlement.fail_changeset(reason)
      |> Repo.update()
      |> tap(fn {:ok, s} -> broadcast_settlement_event(s.merchant_id, :settlement_failed, s) end)
    else
      {:error, :invalid_status}
    end
  end

  # ============================================================================
  # Statistics Functions
  # ============================================================================

  @doc """
  Gets settlement statistics for a merchant.
  """
  def get_settlement_stats(merchant_id) do
    # Total settled amount (completed settlements)
    total_settled =
      from(s in Settlement,
        where: s.merchant_id == ^merchant_id and s.status == :completed,
        select: sum(s.amount)
      )
      |> Repo.one() || 0

    # Count of completed settlements
    total_settlements =
      from(s in Settlement,
        where: s.merchant_id == ^merchant_id and s.status == :completed,
        select: count(s.id)
      )
      |> Repo.one() || 0

    # Last settlement
    last_settlement =
      from(s in Settlement,
        where: s.merchant_id == ^merchant_id and s.status == :completed,
        order_by: [desc: s.completed_at],
        limit: 1
      )
      |> Repo.one()

    # Pending settlement amount
    pending_amount = get_settleable_amount(merchant_id)

    %{
      total_settled: total_settled,
      total_settlements: total_settlements,
      last_settlement: last_settlement,
      pending_amount: pending_amount,
      next_settlement_date: calculate_next_settlement_date()
    }
  end

  # ============================================================================
  # Private Helper Functions
  # ============================================================================

  defp calculate_fees(gross_amount) do
    trunc(gross_amount * @fee_percentage)
  end

  defp calculate_net_amount(gross_amount) do
    gross_amount - calculate_fees(gross_amount)
  end

  defp calculate_next_settlement_date do
    # Settlements happen daily at midnight
    today = Date.utc_today()
    Date.add(today, 1)
  end

  defp broadcast_settlement_event(merchant_id, event, settlement) do
    Phoenix.PubSub.broadcast(
      InsurLedger.PubSub,
      "merchant:#{merchant_id}",
      {event, settlement}
    )
  end
end
