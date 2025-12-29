defmodule InsurLedger.Insurance.Brokers do
  @moduledoc """
  The Brokers context manages broker entities and their operations.

  Brokers are business entities that:
  - Register on the platform to manage insurance agents
  - Receive commission payouts from policies sold by their agents
  - Have a Paystack subaccount for split payments
  - Have a ledger account for tracking commission balances

  Broker lifecycle:
  - pending_verification: Newly registered, awaiting KYC/compliance verification
  - active: Verified and operational
  - suspended: Temporarily disabled (compliance, fraud, etc.)
  """

  import Ecto.Query
  alias InsurLedger.Repo
  alias InsurLedger.Ledger
  alias InsurLedger.Insurance.Broker

  require Logger

  # ============================================================================
  # Broker CRUD Operations
  # ============================================================================

  @doc """
  Creates a new broker with an associated commission ledger account.

  ## Parameters
  - attrs: Map containing:
    - :business_name (required)
    - :owner_id (required) - The user who owns this brokerage
    - :contact_phone (required) - Must be valid Ghana/Nigeria format
    - :contact_email (required)
    - :trading_name (optional)
    - :address (optional)
    - :registration_number (optional)
    - :tax_id (optional)
    - :license_number (optional)
    - :broker_commission_rate (optional, default: 10.00%)
    - :preferred_currency (optional, default: "GHS")
    - :bank_code (optional)
    - :bank_account_number (optional)
    - :bank_account_name (optional)

  ## Returns
  - {:ok, broker} on success with commission_account linked
  - {:error, changeset} on validation failure
  """
  def create_broker(attrs) do
    Repo.transaction(fn ->
      with {:ok, broker} <- create_broker_record(attrs),
           {:ok, commission_account} <- create_commission_account(broker),
           {:ok, broker} <- link_commission_account(broker, commission_account) do
        broker
      else
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
  end

  defp create_broker_record(attrs) do
    %Broker{}
    |> Broker.create_changeset(attrs)
    |> Repo.insert()
  end

  defp create_commission_account(broker) do
    # Generate unique account code for broker commission
    code = "BROKER-COMM-#{broker.broker_code}"

    Ledger.create_account(%{
      code: code,
      name: "Commission - #{broker.business_name}",
      account_type: :liability,
      currency: broker.preferred_currency
    })
  end

  defp link_commission_account(broker, account) do
    broker
    |> Broker.commission_account_changeset(account.id)
    |> Repo.update()
  end

  @doc """
  Gets a broker by ID.

  Returns nil if not found.
  """
  def get_broker(id) do
    Repo.get(Broker, id)
  end

  @doc """
  Gets a broker by ID.

  Raises Ecto.NoResultsError if not found.
  """
  def get_broker!(id) do
    Repo.get!(Broker, id)
  end

  @doc """
  Gets a broker by broker_code.

  ## Returns
  - {:ok, broker} if found
  - {:error, :not_found} if not found
  """
  def get_broker_by_code(code) do
    case Repo.get_by(Broker, broker_code: code) do
      nil -> {:error, :not_found}
      broker -> {:ok, broker}
    end
  end

  @doc """
  Gets a broker for a specific owner (user).

  ## Returns
  - {:ok, broker} if found
  - {:error, :not_found} if not found
  """
  def get_broker_for_owner(owner_id) do
    case Repo.get_by(Broker, owner_id: owner_id) do
      nil -> {:error, :not_found}
      broker -> {:ok, broker}
    end
  end

  @doc """
  Lists all brokers with optional filters.

  ## Options
  - :limit - Maximum number of brokers to return (default: 100)
  - :offset - Number of records to skip (default: 0)
  - :status - Filter by status (:active, :pending_verification, :suspended)
  - :currency - Filter by preferred_currency ("GHS" or "NGN")
  """
  def list_brokers(opts \\ []) do
    limit = Keyword.get(opts, :limit, 100)
    offset = Keyword.get(opts, :offset, 0)
    status = Keyword.get(opts, :status)
    currency = Keyword.get(opts, :currency)

    query =
      from b in Broker,
        order_by: [desc: b.inserted_at],
        limit: ^limit,
        offset: ^offset

    query =
      if status do
        where(query, [b], b.status == ^status)
      else
        query
      end

    query =
      if currency do
        where(query, [b], b.preferred_currency == ^currency)
      else
        query
      end

    Repo.all(query)
  end

  @doc """
  Counts total brokers matching the given filters.

  ## Options
  - :status - Filter by status
  - :currency - Filter by preferred_currency
  """
  def count_brokers(opts \\ []) do
    status = Keyword.get(opts, :status)
    currency = Keyword.get(opts, :currency)

    query = from(b in Broker)

    query =
      if status do
        where(query, [b], b.status == ^status)
      else
        query
      end

    query =
      if currency do
        where(query, [b], b.preferred_currency == ^currency)
      else
        query
      end

    Repo.aggregate(query, :count)
  end

  # ============================================================================
  # Broker Status Management
  # ============================================================================

  @doc """
  Verifies a broker, transitioning from pending_verification to active.

  Also sets verified_at timestamp.

  ## Returns
  - {:ok, broker} on success
  - {:error, changeset} on failure
  """
  def verify_broker(%Broker{} = broker) do
    broker
    |> Broker.verify_changeset()
    |> Repo.update()
  end

  @doc """
  Suspends a broker with a reason.

  Suspended brokers cannot accept new policies.

  ## Parameters
  - broker: The broker to suspend
  - reason: A description of why the broker is being suspended

  ## Returns
  - {:ok, broker} on success
  - {:error, changeset} on failure
  """
  def suspend_broker(%Broker{} = broker, reason) do
    broker
    |> Broker.suspend_changeset(reason)
    |> Repo.update()
  end

  @doc """
  Reactivates a suspended broker.

  ## Returns
  - {:ok, broker} on success
  - {:error, changeset} on failure
  """
  def reactivate_broker(%Broker{} = broker) do
    broker
    |> Broker.reactivate_changeset()
    |> Repo.update()
  end

  # ============================================================================
  # Broker Settings
  # ============================================================================

  @doc """
  Updates broker settings.

  ## Parameters
  - broker: The broker to update
  - attrs: Map containing updatable fields:
    - :business_name
    - :trading_name
    - :contact_phone
    - :contact_email
    - :address
    - :broker_commission_rate
    - :preferred_currency
    - :bank_code
    - :bank_account_number
    - :bank_account_name
    - :metadata

  ## Returns
  - {:ok, broker} on success
  - {:error, changeset} on validation failure
  """
  def update_broker_settings(%Broker{} = broker, attrs) do
    broker
    |> Broker.settings_changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Updates broker bank details for commission payouts.

  ## Parameters
  - broker: The broker to update
  - attrs: Map containing:
    - :bank_code (required)
    - :bank_account_number (required)
    - :bank_account_name (required)

  ## Returns
  - {:ok, broker} on success
  - {:error, changeset} on validation failure
  """
  def update_broker_bank_details(%Broker{} = broker, attrs) do
    broker
    |> Broker.bank_details_changeset(attrs)
    |> Repo.update()
  end

  # ============================================================================
  # Paystack Integration
  # ============================================================================

  @doc """
  Links a Paystack subaccount code to a broker.

  This is called after successfully creating a subaccount with Paystack.

  ## Parameters
  - broker: The broker to update
  - subaccount_code: The Paystack subaccount code (e.g., "ACCT_xxx")

  ## Returns
  - {:ok, broker} on success
  - {:error, changeset} on failure
  """
  def link_paystack_subaccount(%Broker{} = broker, subaccount_code) do
    broker
    |> Broker.paystack_subaccount_changeset(subaccount_code)
    |> Repo.update()
  end

  # ============================================================================
  # Broker Statistics & Balance
  # ============================================================================

  @doc """
  Gets statistics for a broker.

  ## Returns
  A map containing:
  - :agents_count - Total number of agents
  - :active_agents_count - Number of active agents
  - :policies_count - Total policies (will be 0 until Policy schema is implemented)
  - :pending_commission - Total pending commission amount (in pesewas/kobo)
  """
  def get_broker_stats(%Broker{} = broker) do
    broker = Repo.preload(broker, [:agents])

    agents_count = length(broker.agents)

    active_agents_count =
      Enum.count(broker.agents, fn agent ->
        agent.status == :active
      end)

    # Policies count will be added once Policy schema is implemented
    policies_count = 0

    # Pending commission calculation will be added once Commission schema is implemented
    pending_commission = 0

    %{
      agents_count: agents_count,
      active_agents_count: active_agents_count,
      policies_count: policies_count,
      pending_commission: pending_commission
    }
  end

  @doc """
  Gets the commission balance for a broker from their ledger account.

  ## Returns
  - {:ok, balance} where balance is in smallest currency unit (pesewas/kobo)
  - {:error, :no_commission_account} if broker has no linked commission account
  """
  def get_broker_balance(%Broker{} = broker) do
    broker = Repo.preload(broker, [:commission_account])

    case broker.commission_account do
      nil ->
        {:error, :no_commission_account}

      account ->
        {:ok, account.balance}
    end
  end

  @doc """
  Gets a broker with preloaded associations.

  ## Options
  - :preload - List of associations to preload (default: [])

  ## Examples

      get_broker_with_preloads(broker_id, preload: [:agents, :policies])
  """
  def get_broker_with_preloads(id, opts \\ []) do
    preloads = Keyword.get(opts, :preload, [])

    Broker
    |> Repo.get(id)
    |> case do
      nil -> nil
      broker -> Repo.preload(broker, preloads)
    end
  end

  @doc """
  Checks if a broker can accept new policies.

  A broker can accept policies if:
  - Status is :active
  - Has a linked commission account
  - (Optional) Has a linked Paystack subaccount for split payments

  ## Returns
  - {:ok, :can_accept} if broker can accept policies
  - {:error, reason} if broker cannot accept policies
  """
  def can_accept_policies?(%Broker{} = broker) do
    cond do
      broker.status != :active ->
        {:error, :broker_not_active}

      is_nil(broker.commission_account_id) ->
        {:error, :no_commission_account}

      true ->
        {:ok, :can_accept}
    end
  end
end
