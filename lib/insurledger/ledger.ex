defmodule InsurLedger.Ledger do
  @moduledoc """
  The Ledger context implements double-entry bookkeeping for the payment platform.

  Key principles:
  - Every transaction creates balanced entries (debits = credits)
  - Accounts are locked using SELECT FOR UPDATE to prevent race conditions
  - Liability accounts (user wallets) cannot go negative
  - Entries are immutable - they form an append-only audit trail

  All amounts are in pesewas (1 GHS = 100 pesewas).
  """

  import Ecto.Query, warn: false
  alias InsurLedger.Repo
  alias InsurLedger.Ledger.{Account, Entry}

  # ===========================================
  # Account Management
  # ===========================================

  @doc """
  Creates a new ledger account.

  ## Examples

      iex> create_account(%{code: "WALLET:user_123", name: "User Wallet", account_type: :liability})
      {:ok, %Account{}}

      iex> create_account(%{})
      {:error, %Ecto.Changeset{}}
  """
  def create_account(attrs \\ %{}) do
    %Account{}
    |> Account.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Gets an account by ID. Raises if not found.
  """
  def get_account!(id), do: Repo.get!(Account, id)

  @doc """
  Gets an account by its unique code.

  ## Examples

      iex> get_account_by_code("WALLET:user_123")
      {:ok, %Account{}}

      iex> get_account_by_code("NONEXISTENT")
      {:error, :not_found}
  """
  def get_account_by_code(code) do
    case Repo.get_by(Account, code: code) do
      nil -> {:error, :not_found}
      account -> {:ok, account}
    end
  end

  @doc """
  Locks an account, preventing further credits or debits.
  Used for fraud prevention, account closure, or investigation.
  """
  def lock_account(%Account{} = account) do
    account
    |> Account.lock_changeset()
    |> Repo.update()
  end

  # ===========================================
  # Credit and Debit Operations
  # ===========================================

  @doc """
  Credits an account (increases balance).

  Creates a positive entry and updates the account balance atomically.
  Uses row-level locking to prevent race conditions.

  ## Parameters
  - account: The account to credit
  - amount: Amount in pesewas (must be positive)
  - transaction_id: UUID grouping related entries
  - description: Human-readable description for audit

  ## Returns
  - `{:ok, %Entry{}}` on success
  - `{:error, :account_locked}` if account is frozen
  - `{:error, changeset}` on validation failure
  """
  def credit(%Account{} = account, amount, transaction_id, description)
      when is_integer(amount) and amount > 0 do
    execute_entry(account, amount, transaction_id, description)
  end

  @doc """
  Debits an account (decreases balance).

  Creates a negative entry and updates the account balance atomically.
  For liability accounts, fails if balance would go negative.

  ## Parameters
  - account: The account to debit
  - amount: Amount in pesewas (must be positive, will be negated internally)
  - transaction_id: UUID grouping related entries
  - description: Human-readable description for audit

  ## Returns
  - `{:ok, %Entry{}}` on success
  - `{:error, :insufficient_balance}` if balance would go negative
  - `{:error, :account_locked}` if account is frozen
  """
  def debit(%Account{} = account, amount, transaction_id, description)
      when is_integer(amount) and amount > 0 do
    execute_entry(account, -amount, transaction_id, description)
  end

  # Private helper that handles both credit and debit with row-level locking
  defp execute_entry(%Account{id: account_id}, amount, transaction_id, description) do
    Repo.transaction(fn ->
      # Lock the account row with FOR UPDATE to prevent concurrent modifications
      locked_account =
        Account
        |> where(id: ^account_id)
        |> lock("FOR UPDATE")
        |> Repo.one!()

      # Check if account is frozen
      if Account.locked?(locked_account) do
        Repo.rollback(:account_locked)
      end

      new_balance = locked_account.balance + amount

      # For liability accounts, check for sufficient balance on debits
      if locked_account.account_type == :liability and new_balance < 0 do
        Repo.rollback(:insufficient_balance)
      end

      # Update account balance
      {:ok, _updated_account} =
        locked_account
        |> Account.balance_changeset(new_balance)
        |> Repo.update()

      # Create the entry
      entry_attrs = %{
        account_id: locked_account.id,
        amount: amount,
        balance_after: new_balance,
        transaction_id: transaction_id,
        description: description
      }

      case %Entry{} |> Entry.changeset(entry_attrs) |> Repo.insert() do
        {:ok, entry} -> entry
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
  end

  # ===========================================
  # Transfer Operations
  # ===========================================

  @doc """
  Transfers funds between two accounts atomically.

  Creates a balanced pair of entries (debit from source, credit to destination)
  within a single transaction. Uses row-level locking on both accounts.

  ## Parameters
  - source: Account to debit
  - destination: Account to credit
  - amount: Amount in pesewas (must be positive)
  - description: Human-readable description

  ## Returns
  - `{:ok, {debit_entry, credit_entry}}` on success
  - `{:error, :same_account}` if source == destination
  - `{:error, :invalid_amount}` if amount <= 0
  - `{:error, :insufficient_balance}` if source has insufficient funds
  - `{:error, :account_locked}` if either account is frozen
  """
  def transfer(%Account{id: source_id}, %Account{id: dest_id}, _amount, _description)
      when source_id == dest_id do
    {:error, :same_account}
  end

  def transfer(_source, _destination, amount, _description) when amount <= 0 do
    {:error, :invalid_amount}
  end

  def transfer(%Account{id: source_id}, %Account{id: dest_id}, amount, description)
      when is_integer(amount) and amount > 0 do
    transaction_id = Ecto.UUID.generate()

    Repo.transaction(fn ->
      # Lock both accounts in consistent order (by ID) to prevent deadlocks
      [first_id, second_id] = Enum.sort([source_id, dest_id])

      first_account =
        Account
        |> where(id: ^first_id)
        |> lock("FOR UPDATE")
        |> Repo.one!()

      second_account =
        Account
        |> where(id: ^second_id)
        |> lock("FOR UPDATE")
        |> Repo.one!()

      # Identify which is source and destination
      {source_account, dest_account} =
        if first_account.id == source_id do
          {first_account, second_account}
        else
          {second_account, first_account}
        end

      # Check for locked accounts
      if Account.locked?(source_account) or Account.locked?(dest_account) do
        Repo.rollback(:account_locked)
      end

      # Check source balance for liability accounts
      new_source_balance = source_account.balance - amount

      if source_account.account_type == :liability and new_source_balance < 0 do
        Repo.rollback(:insufficient_balance)
      end

      new_dest_balance = dest_account.balance + amount

      # Update source account
      {:ok, _} =
        source_account
        |> Account.balance_changeset(new_source_balance)
        |> Repo.update()

      # Update destination account
      {:ok, _} =
        dest_account
        |> Account.balance_changeset(new_dest_balance)
        |> Repo.update()

      # Create debit entry (negative amount)
      {:ok, debit_entry} =
        %Entry{}
        |> Entry.changeset(%{
          account_id: source_account.id,
          amount: -amount,
          balance_after: new_source_balance,
          transaction_id: transaction_id,
          description: description
        })
        |> Repo.insert()

      # Create credit entry (positive amount)
      {:ok, credit_entry} =
        %Entry{}
        |> Entry.changeset(%{
          account_id: dest_account.id,
          amount: amount,
          balance_after: new_dest_balance,
          transaction_id: transaction_id,
          description: description
        })
        |> Repo.insert()

      {debit_entry, credit_entry}
    end)
  end

  # ===========================================
  # Entry Queries
  # ===========================================

  @doc """
  Lists all entries for an account, ordered by insertion time.
  """
  def list_entries(%Account{id: account_id}) do
    Entry
    |> where(account_id: ^account_id)
    |> order_by(asc: :inserted_at)
    |> Repo.all()
  end

  @doc """
  Gets all entries for a given transaction ID.
  In a balanced ledger, these entries should sum to zero.
  """
  def get_entries_by_transaction(transaction_id) do
    Entry
    |> where(transaction_id: ^transaction_id)
    |> order_by(asc: :inserted_at)
    |> Repo.all()
  end

  @doc """
  Gets entries for an account with pagination support.

  Options:
  - :limit - max entries to return (default: 50)
  - :offset - entries to skip (default: 0)
  """
  def get_entries_by_account(account_id, opts \\ []) when is_binary(account_id) do
    limit = Keyword.get(opts, :limit, 50)
    offset = Keyword.get(opts, :offset, 0)

    Entry
    |> where(account_id: ^account_id)
    |> order_by(desc: :inserted_at)
    |> limit(^limit)
    |> offset(^offset)
    |> Repo.all()
  end

  # ===========================================
  # Customer Wallet Convenience Functions
  # ===========================================

  @doc """
  Gets or creates a wallet account for a user.

  User wallets are liability accounts (the platform owes them money).
  """
  def get_or_create_wallet(user_id) when is_binary(user_id) do
    wallet_code = "WALLET:#{user_id}"

    case get_account_by_code(wallet_code) do
      {:ok, account} ->
        {:ok, account}

      {:error, :not_found} ->
        create_account(%{
          code: wallet_code,
          name: "User Wallet",
          account_type: :liability
        })
    end
  end

  @doc """
  Credits a user's wallet (increases their balance).

  Convenience wrapper that handles account lookup/creation.
  Amount is in pesewas.
  """
  def credit_account(user_id, amount, description) when is_binary(user_id) and is_integer(amount) and amount > 0 do
    with {:ok, wallet} <- get_or_create_wallet(user_id) do
      transaction_id = Ecto.UUID.generate()
      credit(wallet, amount, transaction_id, description)
    end
  end

  @doc """
  Debits a user's wallet (decreases their balance).

  Convenience wrapper that handles account lookup.
  Fails if wallet doesn't exist or has insufficient balance.
  Amount is in pesewas.
  """
  def debit_account(user_id, amount, description) when is_binary(user_id) and is_integer(amount) and amount > 0 do
    with {:ok, wallet} <- get_or_create_wallet(user_id) do
      transaction_id = Ecto.UUID.generate()
      debit(wallet, amount, transaction_id, description)
    end
  end

  @doc """
  Gets the current balance for a user.

  Returns 0 if the user has no wallet yet.
  """
  def get_balance(user_id) when is_binary(user_id) do
    wallet_code = "WALLET:#{user_id}"

    case get_account_by_code(wallet_code) do
      {:ok, account} -> account.balance
      {:error, :not_found} -> 0
    end
  end

  @doc """
  Lists transaction history for a user's wallet.

  Options:
  - :limit - max entries to return (default: 50)
  - :offset - entries to skip (default: 0)
  - :start_date - filter entries from this date
  - :end_date - filter entries until this date

  Returns entries with type (:credit or :debit) added.
  """
  def list_user_transactions(user_id, opts \\ []) when is_binary(user_id) do
    wallet_code = "WALLET:#{user_id}"

    case get_account_by_code(wallet_code) do
      {:ok, account} ->
        limit = Keyword.get(opts, :limit, 50)
        offset = Keyword.get(opts, :offset, 0)
        start_date = Keyword.get(opts, :start_date)
        end_date = Keyword.get(opts, :end_date)

        query =
          Entry
          |> where(account_id: ^account.id)
          |> order_by(desc: :inserted_at)

        query =
          if start_date do
            start_datetime = DateTime.new!(start_date, ~T[00:00:00], "Etc/UTC")
            where(query, [e], e.inserted_at >= ^start_datetime)
          else
            query
          end

        query =
          if end_date do
            end_datetime = DateTime.new!(end_date, ~T[23:59:59], "Etc/UTC")
            where(query, [e], e.inserted_at <= ^end_datetime)
          else
            query
          end

        entries =
          query
          |> limit(^limit)
          |> offset(^offset)
          |> Repo.all()

        # Add type indicator for each entry
        entries_with_type =
          Enum.map(entries, fn entry ->
            type = if entry.amount > 0, do: :credit, else: :debit
            Map.put(entry, :type, type)
          end)

        {:ok, entries_with_type}

      {:error, :not_found} ->
        {:ok, []}
    end
  end

  @doc """
  Lists transactions for a user. Alias for list_user_transactions.

  Options:
  - :type - :credit or :debit to filter by transaction type
  - :limit - max entries to return (default: 50)
  - :offset - entries to skip (default: 0)
  - :from - filter entries from this datetime
  - :to - filter entries until this datetime
  """
  def list_transactions(user_id, opts \\ []) when is_binary(user_id) do
    wallet_code = "WALLET:#{user_id}"

    case get_account_by_code(wallet_code) do
      {:ok, account} ->
        type_filter = Keyword.get(opts, :type)
        limit = Keyword.get(opts, :limit, 50)
        offset = Keyword.get(opts, :offset, 0)
        from_date = Keyword.get(opts, :from)
        to_date = Keyword.get(opts, :to)

        query =
          Entry
          |> where(account_id: ^account.id)
          |> order_by(desc: :inserted_at)

        query = apply_date_filters(query, from_date, to_date)
        query = apply_type_filter(query, type_filter)

        entries =
          query
          |> limit(^limit)
          |> offset(^offset)
          |> Repo.all()

        # Add type indicator for each entry
        Enum.map(entries, fn entry ->
          type = if entry.amount > 0, do: :credit, else: :debit
          Map.put(entry, :type, type)
        end)

      {:error, :not_found} ->
        []
    end
  end

  @doc """
  Counts transactions for a user. Used for pagination.

  Options:
  - :type - :credit or :debit to filter by transaction type
  - :from - filter entries from this datetime
  - :to - filter entries until this datetime
  """
  def count_transactions(user_id, opts \\ []) when is_binary(user_id) do
    wallet_code = "WALLET:#{user_id}"

    case get_account_by_code(wallet_code) do
      {:ok, account} ->
        type_filter = Keyword.get(opts, :type)
        from_date = Keyword.get(opts, :from)
        to_date = Keyword.get(opts, :to)

        query =
          Entry
          |> where(account_id: ^account.id)

        query = apply_date_filters(query, from_date, to_date)
        query = apply_type_filter(query, type_filter)

        Repo.aggregate(query, :count)

      {:error, :not_found} ->
        0
    end
  end

  defp apply_date_filters(query, nil, nil), do: query
  defp apply_date_filters(query, from_date, to_date) do
    query
    |> maybe_filter_from(from_date)
    |> maybe_filter_to(to_date)
  end

  defp maybe_filter_from(query, nil), do: query
  defp maybe_filter_from(query, from_date) do
    where(query, [e], e.inserted_at >= ^from_date)
  end

  defp maybe_filter_to(query, nil), do: query
  defp maybe_filter_to(query, to_date) do
    where(query, [e], e.inserted_at <= ^to_date)
  end

  defp apply_type_filter(query, nil), do: query
  defp apply_type_filter(query, :credit), do: where(query, [e], e.amount > 0)
  defp apply_type_filter(query, :debit), do: where(query, [e], e.amount < 0)

  @doc """
  Counts total transactions for a user's wallet.
  Used for pagination metadata.
  """
  def count_user_transactions(user_id, opts \\ []) when is_binary(user_id) do
    wallet_code = "WALLET:#{user_id}"

    case get_account_by_code(wallet_code) do
      {:ok, account} ->
        start_date = Keyword.get(opts, :start_date)
        end_date = Keyword.get(opts, :end_date)

        query =
          Entry
          |> where(account_id: ^account.id)

        query =
          if start_date do
            start_datetime = DateTime.new!(start_date, ~T[00:00:00], "Etc/UTC")
            where(query, [e], e.inserted_at >= ^start_datetime)
          else
            query
          end

        query =
          if end_date do
            end_datetime = DateTime.new!(end_date, ~T[23:59:59], "Etc/UTC")
            where(query, [e], e.inserted_at <= ^end_datetime)
          else
            query
          end

        Repo.aggregate(query, :count)

      {:error, :not_found} ->
        0
    end
  end
end
