defmodule InsurLedger.Insurance.Policies do
  @moduledoc """
  The Policies context manages insurance policy lifecycle and operations.

  Policies are the core business entity representing insurance contracts:
  - Created by agents on behalf of customers
  - Underwritten by insurers through the broker
  - Commission rates captured at creation time for accurate splits
  - State machine-driven lifecycle from draft to active/expired

  Policy lifecycle:
  - draft: Initial creation, editable
  - pending_payment: Awaiting customer payment
  - paid: Payment received, ready for submission
  - submitted: Sent to insurer for processing
  - active: Policy is in force
  - expired: Coverage period ended
  - cancelled: Policy cancelled before expiry
  - rejected: Rejected by insurer
  """

  import Ecto.Query
  alias InsurLedger.Repo
  alias InsurLedger.Insurance.Policy
  alias InsurLedger.Insurance.Agent
  alias InsurLedger.Insurance.Insurer

  require Logger

  # ============================================================================
  # Policy CRUD Operations
  # ============================================================================

  @doc """
  Creates a new policy draft for an agent.

  Captures commission rates from the agent and broker at creation time
  to ensure accurate commission calculations even if rates change later.

  ## Parameters
  - agent: The agent creating the policy
  - insurer: The insurer underwriting the policy
  - attrs: Map containing:
    - :policy_type (required) - Type of insurance
    - :customer_name (required)
    - :customer_phone (required)
    - :premium_amount (required) - In pesewas/kobo
    - :sum_insured (required) - In pesewas/kobo
    - :currency (required) - "GHS" or "NGN"
    - :cover_start_date (required)
    - :cover_end_date (required)
    - Other customer details

  ## Returns
  - {:ok, policy} on success
  - {:error, changeset} on validation failure
  - {:error, :agent_cannot_sell} if agent is not active
  - {:error, :insurer_not_active} if insurer is not accepting policies
  - {:error, :product_not_supported} if insurer doesn't support the policy type
  """
  def create_policy(%Agent{} = agent, %Insurer{} = insurer, attrs) do
    agent = Repo.preload(agent, [:broker])
    policy_type = attrs[:policy_type] || attrs["policy_type"]

    with :ok <- validate_agent_can_sell(agent),
         :ok <- validate_insurer_active(insurer),
         :ok <- validate_product_supported(insurer, policy_type),
         {:ok, rates} <- get_commission_rates(insurer, policy_type, agent) do
      attrs =
        attrs
        |> Map.put(:agent_id, agent.id)
        |> Map.put(:insurer_id, insurer.id)
        |> Map.put(:broker_id, agent.broker_id)
        |> Map.put(:agent_commission_rate, rates.agent)
        |> Map.put(:broker_commission_rate, rates.broker)

      %Policy{}
      |> Policy.create_changeset(attrs)
      |> Repo.insert()
    end
  end

  defp validate_agent_can_sell(%Agent{status: :active}), do: :ok
  defp validate_agent_can_sell(_), do: {:error, :agent_cannot_sell}

  defp validate_insurer_active(%Insurer{status: :active}), do: :ok
  defp validate_insurer_active(_), do: {:error, :insurer_not_active}

  defp validate_product_supported(%Insurer{} = insurer, policy_type) do
    policy_type_str = to_string(policy_type)

    if Insurer.supports_product?(insurer, policy_type_str) do
      :ok
    else
      {:error, :product_not_supported}
    end
  end

  defp get_commission_rates(%Insurer{} = insurer, policy_type, %Agent{} = agent) do
    policy_type_str = to_string(policy_type)

    case Insurer.get_commission_rates(insurer, policy_type_str) do
      {:ok, insurer_rates} ->
        # Agent gets their configured commission rate (capped by insurer's agent rate)
        insurer_agent_rate = Decimal.new(insurer_rates.agent)
        agent_rate = Decimal.min(agent.commission_rate, insurer_agent_rate)

        # Broker gets the insurer's broker rate
        broker_rate = Decimal.new(insurer_rates.broker)

        {:ok, %{agent: agent_rate, broker: broker_rate}}

      {:error, _} = error ->
        error
    end
  end

  @doc """
  Gets a policy by ID.

  Returns nil if not found.
  """
  def get_policy(id) do
    Repo.get(Policy, id)
  end

  @doc """
  Gets a policy by ID.

  Raises Ecto.NoResultsError if not found.
  """
  def get_policy!(id) do
    Repo.get!(Policy, id)
  end

  @doc """
  Gets a policy by internal reference.

  ## Returns
  - {:ok, policy} if found
  - {:error, :not_found} if not found
  """
  def get_policy_by_reference(reference) do
    case Repo.get_by(Policy, internal_reference: reference) do
      nil -> {:error, :not_found}
      policy -> {:ok, policy}
    end
  end

  @doc """
  Gets a policy by policy number (insurer-assigned).

  ## Returns
  - {:ok, policy} if found
  - {:error, :not_found} if not found
  """
  def get_policy_by_number(policy_number) do
    case Repo.get_by(Policy, policy_number: policy_number) do
      nil -> {:error, :not_found}
      policy -> {:ok, policy}
    end
  end

  @doc """
  Updates a draft policy.

  Only draft policies can be updated.

  ## Returns
  - {:ok, policy} on success
  - {:error, changeset} on validation failure or if policy is not a draft
  """
  def update_policy(%Policy{} = policy, attrs) do
    policy
    |> Policy.update_changeset(attrs)
    |> Repo.update()
  end

  # ============================================================================
  # Policy State Transitions
  # ============================================================================

  @doc """
  Transitions a policy to pending_payment status.

  Called when the agent finalizes the policy and it's ready for customer payment.

  ## Returns
  - {:ok, policy} on success
  - {:error, changeset} if policy is not in draft status
  """
  def initiate_payment(%Policy{} = policy) do
    policy
    |> Policy.pending_payment_changeset()
    |> Repo.update()
  end

  @doc """
  Marks a policy as paid.

  Called after successful payment verification.

  ## Returns
  - {:ok, policy} on success
  - {:error, changeset} if policy is not in pending_payment status
  """
  def mark_paid(%Policy{} = policy) do
    policy
    |> Policy.paid_changeset()
    |> Repo.update()
  end

  @doc """
  Submits a paid policy to the insurer.

  Called to initiate the policy submission workflow.

  ## Returns
  - {:ok, policy} on success
  - {:error, changeset} if policy is not in paid status
  """
  def submit_to_insurer(%Policy{} = policy) do
    policy
    |> Policy.submit_changeset()
    |> Repo.update()
  end

  @doc """
  Activates a policy with the insurer-assigned policy number.

  Called after successful insurer response.

  ## Parameters
  - policy: The submitted policy
  - attrs: Map containing:
    - :policy_number (required) - Insurer-assigned policy number
    - :insurer_policy_id (optional) - Insurer's internal ID
    - :insurer_response (optional) - Full response data

  ## Returns
  - {:ok, policy} on success
  - {:error, changeset} on validation failure or if not submitted
  """
  def activate_policy(%Policy{} = policy, attrs) do
    policy
    |> Policy.activate_changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Rejects a submitted policy.

  Called when the insurer rejects the policy.

  ## Parameters
  - policy: The submitted policy
  - reason: Rejection reason string
  - response: Optional insurer response data

  ## Returns
  - {:ok, policy} on success
  - {:error, changeset} if policy is not in submitted status
  """
  def reject_policy(%Policy{} = policy, reason, response \\ %{}) do
    policy
    |> Policy.reject_changeset(reason, response)
    |> Repo.update()
  end

  @doc """
  Cancels a policy.

  Can be called on any non-terminal policy.

  ## Parameters
  - policy: The policy to cancel
  - reason: Cancellation reason string

  ## Returns
  - {:ok, policy} on success
  - {:error, changeset} if policy is already in a terminal state
  """
  def cancel_policy(%Policy{} = policy, reason) do
    policy
    |> Policy.cancel_changeset(reason)
    |> Repo.update()
  end

  @doc """
  Expires an active policy.

  Called when coverage period ends.

  ## Returns
  - {:ok, policy} on success
  - {:error, changeset} if policy is not active
  """
  def expire_policy(%Policy{} = policy) do
    policy
    |> Policy.expire_changeset()
    |> Repo.update()
  end

  @doc """
  Adds a document reference to a policy.

  ## Parameters
  - policy: The policy to update
  - document: Map containing document details (type, url, name, etc.)

  ## Returns
  - {:ok, policy} on success
  """
  def add_document(%Policy{} = policy, document) when is_map(document) do
    policy
    |> Policy.add_document_changeset(document)
    |> Repo.update()
  end

  @doc """
  Marks a policy as having been notified about expiry.

  ## Returns
  - {:ok, policy} on success
  """
  def mark_expiry_notified(%Policy{} = policy) do
    policy
    |> Policy.expiry_notified_changeset()
    |> Repo.update()
  end

  # ============================================================================
  # Policy Queries
  # ============================================================================

  @doc """
  Lists policies for an agent with optional filters.

  ## Options
  - :limit - Maximum number of policies to return (default: 100)
  - :offset - Number of records to skip (default: 0)
  - :status - Filter by status
  - :policy_type - Filter by policy type
  """
  def list_policies_for_agent(agent_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 100)
    offset = Keyword.get(opts, :offset, 0)
    status = Keyword.get(opts, :status)
    policy_type = Keyword.get(opts, :policy_type)

    query =
      from p in Policy,
        where: p.agent_id == ^agent_id,
        order_by: [desc: p.inserted_at],
        limit: ^limit,
        offset: ^offset

    query = apply_status_filter(query, status)
    query = apply_policy_type_filter(query, policy_type)

    Repo.all(query)
  end

  @doc """
  Lists policies for a broker with optional filters.

  Returns all policies from all agents under this broker.

  ## Options
  - :limit - Maximum number of policies to return (default: 100)
  - :offset - Number of records to skip (default: 0)
  - :status - Filter by status
  - :policy_type - Filter by policy type
  - :agent_id - Filter by specific agent
  """
  def list_policies_for_broker(broker_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 100)
    offset = Keyword.get(opts, :offset, 0)
    status = Keyword.get(opts, :status)
    policy_type = Keyword.get(opts, :policy_type)
    agent_id = Keyword.get(opts, :agent_id)

    query =
      from p in Policy,
        where: p.broker_id == ^broker_id,
        order_by: [desc: p.inserted_at],
        limit: ^limit,
        offset: ^offset

    query = apply_status_filter(query, status)
    query = apply_policy_type_filter(query, policy_type)
    query = apply_agent_filter(query, agent_id)

    Repo.all(query)
  end

  @doc """
  Lists policies for an insurer with optional filters.

  ## Options
  - :limit - Maximum number of policies to return (default: 100)
  - :offset - Number of records to skip (default: 0)
  - :status - Filter by status
  - :policy_type - Filter by policy type
  """
  def list_policies_for_insurer(insurer_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 100)
    offset = Keyword.get(opts, :offset, 0)
    status = Keyword.get(opts, :status)
    policy_type = Keyword.get(opts, :policy_type)

    query =
      from p in Policy,
        where: p.insurer_id == ^insurer_id,
        order_by: [desc: p.inserted_at],
        limit: ^limit,
        offset: ^offset

    query = apply_status_filter(query, status)
    query = apply_policy_type_filter(query, policy_type)

    Repo.all(query)
  end

  @doc """
  Lists policies expiring within the given number of days.

  Returns active policies that haven't been notified yet.

  ## Parameters
  - days: Number of days to look ahead
  - opts: Additional filter options
  """
  def list_expiring_policies(days, opts \\ []) do
    limit = Keyword.get(opts, :limit, 100)
    end_date = Date.add(Date.utc_today(), days)

    from(p in Policy,
      where: p.status == :active,
      where: p.cover_end_date <= ^end_date,
      where: is_nil(p.expiry_notified_at),
      order_by: [asc: p.cover_end_date],
      limit: ^limit
    )
    |> Repo.all()
  end

  @doc """
  Lists policies that need to be expired (coverage ended but still active).
  """
  def list_policies_to_expire(opts \\ []) do
    limit = Keyword.get(opts, :limit, 100)
    today = Date.utc_today()

    from(p in Policy,
      where: p.status == :active,
      where: p.cover_end_date < ^today,
      order_by: [asc: p.cover_end_date],
      limit: ^limit
    )
    |> Repo.all()
  end

  defp apply_status_filter(query, nil), do: query

  defp apply_status_filter(query, status) do
    where(query, [p], p.status == ^status)
  end

  defp apply_policy_type_filter(query, nil), do: query

  defp apply_policy_type_filter(query, policy_type) do
    where(query, [p], p.policy_type == ^policy_type)
  end

  defp apply_agent_filter(query, nil), do: query

  defp apply_agent_filter(query, agent_id) do
    where(query, [p], p.agent_id == ^agent_id)
  end

  # ============================================================================
  # Policy Statistics
  # ============================================================================

  @doc """
  Counts policies for an agent matching the given filters.
  """
  def count_policies_for_agent(agent_id, opts \\ []) do
    status = Keyword.get(opts, :status)
    policy_type = Keyword.get(opts, :policy_type)

    query = from(p in Policy, where: p.agent_id == ^agent_id)
    query = apply_status_filter(query, status)
    query = apply_policy_type_filter(query, policy_type)

    Repo.aggregate(query, :count)
  end

  @doc """
  Counts policies for a broker matching the given filters.
  """
  def count_policies_for_broker(broker_id, opts \\ []) do
    status = Keyword.get(opts, :status)
    policy_type = Keyword.get(opts, :policy_type)
    agent_id = Keyword.get(opts, :agent_id)

    query = from(p in Policy, where: p.broker_id == ^broker_id)
    query = apply_status_filter(query, status)
    query = apply_policy_type_filter(query, policy_type)
    query = apply_agent_filter(query, agent_id)

    Repo.aggregate(query, :count)
  end

  @doc """
  Gets premium totals for an agent.

  ## Options
  - :status - Filter by status (default: :active)
  - :currency - Filter by currency

  ## Returns
  Map with :total_premium and :count
  """
  def get_premium_totals_for_agent(agent_id, opts \\ []) do
    status = Keyword.get(opts, :status, :active)
    currency = Keyword.get(opts, :currency)

    query =
      from p in Policy,
        where: p.agent_id == ^agent_id,
        where: p.status == ^status,
        select: %{
          total_premium: coalesce(sum(p.premium_amount), 0),
          count: count(p.id)
        }

    query =
      if currency do
        where(query, [p], p.currency == ^currency)
      else
        query
      end

    Repo.one(query)
  end

  @doc """
  Gets premium totals for a broker.

  ## Options
  - :status - Filter by status (default: :active)
  - :currency - Filter by currency

  ## Returns
  Map with :total_premium and :count
  """
  def get_premium_totals_for_broker(broker_id, opts \\ []) do
    status = Keyword.get(opts, :status, :active)
    currency = Keyword.get(opts, :currency)

    query =
      from p in Policy,
        where: p.broker_id == ^broker_id,
        where: p.status == ^status,
        select: %{
          total_premium: coalesce(sum(p.premium_amount), 0),
          count: count(p.id)
        }

    query =
      if currency do
        where(query, [p], p.currency == ^currency)
      else
        query
      end

    Repo.one(query)
  end

  @doc """
  Gets policy distribution by type for an agent.

  ## Returns
  List of maps with :policy_type and :count
  """
  def get_policy_type_distribution(agent_id) do
    from(p in Policy,
      where: p.agent_id == ^agent_id,
      group_by: p.policy_type,
      select: %{
        policy_type: p.policy_type,
        count: count(p.id)
      },
      order_by: [desc: count(p.id)]
    )
    |> Repo.all()
  end

  @doc """
  Gets policy status distribution for an agent.

  ## Returns
  List of maps with :status and :count
  """
  def get_status_distribution(agent_id) do
    from(p in Policy,
      where: p.agent_id == ^agent_id,
      group_by: p.status,
      select: %{
        status: p.status,
        count: count(p.id)
      },
      order_by: [desc: count(p.id)]
    )
    |> Repo.all()
  end

  # ============================================================================
  # Policy Helpers
  # ============================================================================

  @doc """
  Gets a policy with preloaded associations.

  ## Options
  - :preload - List of associations to preload (default: [])

  ## Examples

      get_policy_with_preloads(policy_id, preload: [:agent, :insurer, :broker])
  """
  def get_policy_with_preloads(id, opts \\ []) do
    preloads = Keyword.get(opts, :preload, [])

    Policy
    |> Repo.get(id)
    |> case do
      nil -> nil
      policy -> Repo.preload(policy, preloads)
    end
  end

  @doc """
  Searches policies by customer name or phone.

  ## Parameters
  - broker_id: The broker to search within (for security)
  - search_term: The term to search for

  ## Returns
  - List of matching policies
  """
  def search_policies(broker_id, search_term) do
    search_pattern = "%#{search_term}%"

    from(p in Policy,
      where: p.broker_id == ^broker_id,
      where:
        ilike(p.customer_name, ^search_pattern) or
          ilike(p.customer_phone, ^search_pattern) or
          ilike(p.internal_reference, ^search_pattern) or
          ilike(p.policy_number, ^search_pattern),
      order_by: [desc: p.inserted_at],
      limit: 50
    )
    |> Repo.all()
  end

  @doc """
  Calculates commission amounts for a policy.

  Returns the commission breakdown based on captured rates.

  ## Returns
  Map with:
  - :agent_commission - Agent's commission amount
  - :broker_commission - Broker's commission amount
  - :premium_amount - Original premium
  - :currency - Currency code
  """
  def calculate_commissions(%Policy{} = policy) do
    agent_commission =
      policy.premium_amount
      |> Decimal.new()
      |> Decimal.mult(policy.agent_commission_rate)
      |> Decimal.div(100)
      |> Decimal.round(0)
      |> Decimal.to_integer()

    broker_commission =
      policy.premium_amount
      |> Decimal.new()
      |> Decimal.mult(policy.broker_commission_rate)
      |> Decimal.div(100)
      |> Decimal.round(0)
      |> Decimal.to_integer()

    %{
      agent_commission: agent_commission,
      broker_commission: broker_commission,
      premium_amount: policy.premium_amount,
      currency: policy.currency
    }
  end

  @doc """
  Returns the list of valid policy types.
  """
  def valid_policy_types do
    Policy.valid_policy_types()
  end

  @doc """
  Returns the list of valid statuses.
  """
  def valid_statuses do
    Policy.valid_statuses()
  end
end
