defmodule InsurLedger.Insurance.Agents do
  @moduledoc """
  The Agents context manages insurance agents and their operations.

  Agents are individuals who:
  - Sell insurance policies on behalf of a broker
  - Receive commission payouts from policies they sell
  - Have a Paystack subaccount for split payments
  - Have a ledger account for tracking commission balances
  - Must complete KYC verification before becoming active

  Agent lifecycle:
  - pending_kyc: Newly created, awaiting KYC submission
  - kyc_submitted: KYC documents submitted to Smile Identity
  - kyc_failed: KYC verification failed (can resubmit)
  - active: Verified and operational
  - suspended: Temporarily disabled (compliance, fraud, etc.)
  """

  import Ecto.Query
  alias InsurLedger.Repo
  alias InsurLedger.Ledger
  alias InsurLedger.Insurance.Agent
  alias InsurLedger.Insurance.Broker

  require Logger

  # ============================================================================
  # Agent CRUD Operations
  # ============================================================================

  @doc """
  Creates a new agent with an associated commission ledger account.

  Typically called when an agent accepts an invitation from a broker.

  ## Parameters
  - attrs: Map containing:
    - :user_id (required) - The user account for this agent
    - :broker_id (required) - The broker this agent belongs to
    - :first_name (required)
    - :last_name (required)
    - :phone (required) - Must be valid Ghana/Nigeria format
    - :email (optional)
    - :commission_rate (optional, default: 15.00%)

  ## Returns
  - {:ok, agent} on success with commission_account linked
  - {:error, changeset} on validation failure
  """
  def create_agent(attrs) do
    Repo.transaction(fn ->
      with {:ok, agent} <- create_agent_record(attrs),
           {:ok, commission_account} <- create_commission_account(agent),
           {:ok, agent} <- link_commission_account(agent, commission_account) do
        agent
      else
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
  end

  @doc """
  Creates an independent agent (self-registration without broker).

  Independent agents can register directly without a broker invitation.
  They start in pending_kyc status and use a default currency (GHS).
  A broker can be assigned later via assign_broker/2.

  ## Parameters
  - attrs: Map containing:
    - :user_id (required) - The user account for this agent
    - :first_name (required)
    - :last_name (required)
    - :phone (required) - Must be valid Ghana/Nigeria format
    - :email (optional)
    - :commission_rate (optional, default: 15.00%)

  ## Returns
  - {:ok, agent} on success with commission_account linked
  - {:error, changeset} on validation failure
  """
  def create_independent_agent(attrs) do
    Repo.transaction(fn ->
      with {:ok, agent} <- create_independent_agent_record(attrs),
           {:ok, commission_account} <- create_commission_account(agent),
           {:ok, agent} <- link_commission_account(agent, commission_account) do
        agent
      else
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
  end

  defp create_agent_record(attrs) do
    %Agent{}
    |> Agent.create_changeset(attrs)
    |> Repo.insert()
  end

  defp create_independent_agent_record(attrs) do
    %Agent{}
    |> Agent.independent_registration_changeset(attrs)
    |> Repo.insert()
  end

  defp create_commission_account(agent) do
    # Generate unique account code for agent commission
    code = "AGENT-COMM-#{agent.agent_code}"

    # Determine currency from broker, or default to GHS for independent agents
    currency =
      if agent.broker_id do
        broker = Repo.get!(Broker, agent.broker_id)
        broker.preferred_currency
      else
        "GHS"
      end

    Ledger.create_account(%{
      code: code,
      name: "Commission - #{Agent.full_name(agent)}",
      account_type: :liability,
      currency: currency
    })
  end

  defp link_commission_account(agent, account) do
    agent
    |> Agent.commission_account_changeset(account.id)
    |> Repo.update()
  end

  @doc """
  Gets an agent by ID.

  Returns nil if not found.
  """
  def get_agent(id) do
    Repo.get(Agent, id)
  end

  @doc """
  Gets an agent by ID.

  Raises Ecto.NoResultsError if not found.
  """
  def get_agent!(id) do
    Repo.get!(Agent, id)
  end

  @doc """
  Gets an agent by agent_code.

  ## Returns
  - {:ok, agent} if found
  - {:error, :not_found} if not found
  """
  def get_agent_by_code(code) do
    case Repo.get_by(Agent, agent_code: code) do
      nil -> {:error, :not_found}
      agent -> {:ok, agent}
    end
  end

  @doc """
  Gets an agent by KYC reference.

  Used by the Smile Identity webhook to find the agent
  for a completed KYC verification.

  ## Parameters
  - kyc_reference: The Smile Identity job ID / KYC reference

  ## Returns
  - Agent struct if found
  - nil if not found
  """
  def get_agent_by_kyc_reference(kyc_reference) do
    Repo.get_by(Agent, kyc_reference: kyc_reference)
  end

  @doc """
  Gets an agent for a specific user.

  ## Returns
  - {:ok, agent} if found
  - {:error, :not_found} if not found
  """
  def get_agent_for_user(user_id) do
    case Repo.get_by(Agent, user_id: user_id) do
      nil -> {:error, :not_found}
      agent -> {:ok, agent}
    end
  end

  @doc """
  Lists all agents for a broker with optional filters.

  ## Options
  - :limit - Maximum number of agents to return (default: 100)
  - :offset - Number of records to skip (default: 0)
  - :status - Filter by status
  - :kyc_status - Filter by KYC status
  """
  def list_agents_for_broker(broker_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 100)
    offset = Keyword.get(opts, :offset, 0)
    status = Keyword.get(opts, :status)
    kyc_status = Keyword.get(opts, :kyc_status)

    query =
      from a in Agent,
        where: a.broker_id == ^broker_id,
        order_by: [desc: a.inserted_at],
        limit: ^limit,
        offset: ^offset

    query =
      if status do
        where(query, [a], a.status == ^status)
      else
        query
      end

    query =
      if kyc_status do
        where(query, [a], a.kyc_status == ^kyc_status)
      else
        query
      end

    Repo.all(query)
  end

  @doc """
  Counts total agents for a broker matching the given filters.
  """
  def count_agents_for_broker(broker_id, opts \\ []) do
    status = Keyword.get(opts, :status)
    kyc_status = Keyword.get(opts, :kyc_status)

    query = from(a in Agent, where: a.broker_id == ^broker_id)

    query =
      if status do
        where(query, [a], a.status == ^status)
      else
        query
      end

    query =
      if kyc_status do
        where(query, [a], a.kyc_status == ^kyc_status)
      else
        query
      end

    Repo.aggregate(query, :count)
  end

  # ============================================================================
  # KYC Management
  # ============================================================================

  @doc """
  Submits KYC documents for an agent.

  This initiates the KYC verification process with Smile Identity.

  ## Parameters
  - agent: The agent to submit KYC for
  - attrs: Map containing:
    - :id_type (required) - Type of ID document
    - :id_number (required) - ID document number
    - :kyc_reference (required) - Reference from Smile Identity
    - :kyc_data (optional) - Additional KYC data

  ## Returns
  - {:ok, agent} on success
  - {:error, changeset} on validation failure
  """
  def submit_kyc(%Agent{} = agent, attrs) do
    agent
    |> Agent.submit_kyc_changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Processes a KYC verification result from Smile Identity webhook.

  ## Parameters
  - agent: The agent whose KYC was processed
  - result: One of :verified, :failed, or :manual_review
  - kyc_data: Additional data from Smile Identity

  ## Returns
  - {:ok, agent} on success
  - {:error, changeset} on failure
  """
  def process_kyc_result(%Agent{} = agent, result, kyc_data \\ %{})
      when result in [:verified, :failed, :manual_review] do
    agent
    |> Agent.kyc_result_changeset(result, kyc_data)
    |> Repo.update()
  end

  # ============================================================================
  # Agent Status Management
  # ============================================================================

  @doc """
  Activates an agent manually (admin override, bypassing KYC).

  Use with caution - normally agents should be activated via KYC verification.

  ## Returns
  - {:ok, agent} on success
  - {:error, changeset} on failure
  """
  def activate_agent(%Agent{} = agent) do
    agent
    |> Agent.activate_changeset()
    |> Repo.update()
  end

  @doc """
  Suspends an agent with a reason.

  Suspended agents cannot sell policies.

  ## Parameters
  - agent: The agent to suspend
  - reason: A description of why the agent is being suspended

  ## Returns
  - {:ok, agent} on success
  - {:error, changeset} on failure
  """
  def suspend_agent(%Agent{} = agent, reason) do
    agent
    |> Agent.suspend_changeset(reason)
    |> Repo.update()
  end

  @doc """
  Reactivates a suspended agent.

  ## Returns
  - {:ok, agent} on success
  - {:error, changeset} on failure
  """
  def reactivate_agent(%Agent{} = agent) do
    agent
    |> Agent.reactivate_changeset()
    |> Repo.update()
  end

  # ============================================================================
  # Agent Settings
  # ============================================================================

  @doc """
  Updates an agent's profile.

  ## Returns
  - {:ok, agent} on success
  - {:error, changeset} on validation failure
  """
  def update_agent_profile(%Agent{} = agent, attrs) do
    agent
    |> Agent.profile_changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Updates an agent with arbitrary attributes.

  This is a low-level function for updating agent fields directly.
  Prefer specific update functions (update_agent_profile, update_commission_rate)
  when available for proper validation.

  ## Parameters
  - agent: The agent to update
  - attrs: Map of attributes to update

  ## Returns
  - {:ok, agent} on success
  - {:error, changeset} on failure
  """
  def update_agent(%Agent{} = agent, attrs) when is_map(attrs) do
    agent
    |> Ecto.Changeset.change(attrs)
    |> Repo.update()
  end

  @doc """
  Updates an agent's commission rate.

  Only the broker should be able to do this.

  ## Parameters
  - agent: The agent to update
  - rate: The new commission rate (0-50%)

  ## Returns
  - {:ok, agent} on success
  - {:error, changeset} on validation failure
  """
  def update_commission_rate(%Agent{} = agent, rate) do
    agent
    |> Agent.commission_rate_changeset(rate)
    |> Repo.update()
  end

  # ============================================================================
  # Paystack Integration
  # ============================================================================

  @doc """
  Links a Paystack subaccount code to an agent.

  This is called after successfully creating a subaccount with Paystack.

  ## Parameters
  - agent: The agent to update
  - subaccount_code: The Paystack subaccount code (e.g., "ACCT_xxx")

  ## Returns
  - {:ok, agent} on success
  - {:error, changeset} on failure
  """
  def link_paystack_subaccount(%Agent{} = agent, subaccount_code) do
    agent
    |> Agent.paystack_subaccount_changeset(subaccount_code)
    |> Repo.update()
  end

  # ============================================================================
  # Agent Statistics & Balance
  # ============================================================================

  @doc """
  Gets statistics for an agent.

  ## Returns
  A map containing:
  - :policies_count - Total number of policies sold
  - :active_policies_count - Number of currently active policies
  - :pending_commission - Total pending commission amount (in pesewas/kobo)
  - :total_earned - Total commission earned to date
  """
  def get_agent_stats(%Agent{} = agent) do
    agent = Repo.preload(agent, [:policies])

    policies_count = length(agent.policies)

    active_policies_count =
      Enum.count(agent.policies, fn policy ->
        policy.status == :active
      end)

    # Commission calculations will be added once Commission schema is implemented
    pending_commission = 0
    total_earned = 0

    %{
      policies_count: policies_count,
      active_policies_count: active_policies_count,
      pending_commission: pending_commission,
      total_earned: total_earned
    }
  end

  @doc """
  Gets the commission balance for an agent from their ledger account.

  ## Returns
  - {:ok, balance} where balance is in smallest currency unit (pesewas/kobo)
  - {:error, :no_commission_account} if agent has no linked commission account
  """
  def get_agent_balance(%Agent{} = agent) do
    agent = Repo.preload(agent, [:commission_account])

    case agent.commission_account do
      nil ->
        {:error, :no_commission_account}

      account ->
        {:ok, account.balance}
    end
  end

  @doc """
  Gets an agent with preloaded associations.

  ## Options
  - :preload - List of associations to preload (default: [])

  ## Examples

      get_agent_with_preloads(agent_id, preload: [:broker, :policies])
  """
  def get_agent_with_preloads(id, opts \\ []) do
    preloads = Keyword.get(opts, :preload, [])

    Agent
    |> Repo.get(id)
    |> case do
      nil -> nil
      agent -> Repo.preload(agent, preloads)
    end
  end

  @doc """
  Checks if an agent can sell policies.

  An agent can sell policies if:
  - Status is :active
  - Has a linked commission account
  - Broker is active

  ## Returns
  - {:ok, :can_sell} if agent can sell policies
  - {:error, reason} if agent cannot sell policies
  """
  def can_sell_policies?(%Agent{} = agent) do
    agent = Repo.preload(agent, [:broker])

    cond do
      agent.status != :active ->
        {:error, :agent_not_active}

      is_nil(agent.commission_account_id) ->
        {:error, :no_commission_account}

      agent.broker.status != :active ->
        {:error, :broker_not_active}

      true ->
        {:ok, :can_sell}
    end
  end

  @doc """
  Searches agents by name or email within a broker.

  ## Parameters
  - broker_id: The broker to search within
  - search_term: The term to search for

  ## Returns
  - List of matching agents
  """
  def search_agents(broker_id, search_term) do
    search_pattern = "%#{search_term}%"

    from(a in Agent,
      where: a.broker_id == ^broker_id,
      where:
        ilike(a.first_name, ^search_pattern) or
          ilike(a.last_name, ^search_pattern) or
          ilike(a.email, ^search_pattern) or
          ilike(a.agent_code, ^search_pattern),
      order_by: [asc: a.first_name, asc: a.last_name],
      limit: 50
    )
    |> Repo.all()
  end
end
