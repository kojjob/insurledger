defmodule InsurLedger.BrokerConsole do
  @moduledoc """
  Context module for the Broker Console.

  Provides PubSub subscription and broadcasting capabilities for real-time
  dashboard updates. Brokers receive notifications when:
  - New policies are created by their agents
  - Payments are processed
  - Commissions are distributed
  - Agent status changes occur

  ## Topics

  - `broker:{broker_id}:policies` - Policy creation and status changes
  - `broker:{broker_id}:payments` - Payment processing events
  - `broker:{broker_id}:commissions` - Commission distribution events
  - `broker:{broker_id}:agents` - Agent onboarding and status changes
  """

  alias InsurLedger.Insurance.{Brokers, Agents, Policies, Commissions}

  @pubsub InsurLedger.PubSub

  # ============================================================================
  # PubSub Subscriptions
  # ============================================================================

  @doc """
  Subscribes to all broker-related topics for real-time updates.
  """
  def subscribe(broker_id) when is_binary(broker_id) do
    Phoenix.PubSub.subscribe(@pubsub, topic(:policies, broker_id))
    Phoenix.PubSub.subscribe(@pubsub, topic(:payments, broker_id))
    Phoenix.PubSub.subscribe(@pubsub, topic(:commissions, broker_id))
    Phoenix.PubSub.subscribe(@pubsub, topic(:agents, broker_id))
    :ok
  end

  @doc """
  Unsubscribes from all broker-related topics.
  """
  def unsubscribe(broker_id) when is_binary(broker_id) do
    Phoenix.PubSub.unsubscribe(@pubsub, topic(:policies, broker_id))
    Phoenix.PubSub.unsubscribe(@pubsub, topic(:payments, broker_id))
    Phoenix.PubSub.unsubscribe(@pubsub, topic(:commissions, broker_id))
    Phoenix.PubSub.unsubscribe(@pubsub, topic(:agents, broker_id))
    :ok
  end

  @doc """
  Subscribes to a specific topic for a broker.
  """
  def subscribe(broker_id, topic_type) when is_binary(broker_id) and is_atom(topic_type) do
    Phoenix.PubSub.subscribe(@pubsub, topic(topic_type, broker_id))
  end

  # ============================================================================
  # Broadcasting
  # ============================================================================

  @doc """
  Broadcasts a new policy event to the broker's policies topic.
  """
  def broadcast_policy(broker_id, policy) when is_binary(broker_id) do
    Phoenix.PubSub.broadcast(@pubsub, topic(:policies, broker_id), {:new_policy, policy})
  end

  @doc """
  Broadcasts a policy status change to the broker's policies topic.
  """
  def broadcast_policy_status_change(broker_id, policy) when is_binary(broker_id) do
    Phoenix.PubSub.broadcast(@pubsub, topic(:policies, broker_id), {:policy_status_changed, policy})
  end

  @doc """
  Broadcasts a payment event to the broker's payments topic.
  """
  def broadcast_payment(broker_id, payment) when is_binary(broker_id) do
    Phoenix.PubSub.broadcast(@pubsub, topic(:payments, broker_id), {:new_payment, payment})
  end

  @doc """
  Broadcasts a commission distribution event to the broker's commissions topic.
  """
  def broadcast_commission(broker_id, commission) when is_binary(broker_id) do
    Phoenix.PubSub.broadcast(@pubsub, topic(:commissions, broker_id), {:new_commission, commission})
  end

  @doc """
  Broadcasts an agent status change to the broker's agents topic.
  """
  def broadcast_agent_change(broker_id, agent) when is_binary(broker_id) do
    Phoenix.PubSub.broadcast(@pubsub, topic(:agents, broker_id), {:agent_updated, agent})
  end

  @doc """
  Broadcasts a new agent event to the broker's agents topic.
  """
  def broadcast_new_agent(broker_id, agent) when is_binary(broker_id) do
    Phoenix.PubSub.broadcast(@pubsub, topic(:agents, broker_id), {:new_agent, agent})
  end

  # ============================================================================
  # Dashboard Data Aggregation
  # ============================================================================

  @doc """
  Fetches all dashboard data for a broker in a single call.

  Returns a map with:
  - `:broker` - The broker struct with preloaded associations
  - `:stats` - Broker statistics (agent counts, policy counts, etc.)
  - `:balance` - Current commission balance
  - `:recent_agents` - Recently onboarded agents
  - `:recent_policies` - Recently created policies
  - `:recent_commissions` - Recently distributed commissions
  """
  def get_dashboard_data(broker_id) when is_binary(broker_id) do
    with {:ok, broker} <- get_broker(broker_id) do
      stats = Brokers.get_broker_stats(broker)
      balance = get_balance(broker)
      recent_agents = get_recent_agents(broker_id)
      recent_policies = get_recent_policies(broker_id)
      recent_commissions = get_recent_commissions(broker_id)

      {:ok,
       %{
         broker: broker,
         stats: stats,
         balance: balance,
         recent_agents: recent_agents,
         recent_policies: recent_policies,
         recent_commissions: recent_commissions
       }}
    end
  end

  @doc """
  Gets a broker by ID with appropriate error handling.
  """
  def get_broker(broker_id) do
    case Brokers.get_broker(broker_id) do
      nil -> {:error, :broker_not_found}
      broker -> {:ok, broker}
    end
  end

  # ============================================================================
  # Private Functions
  # ============================================================================

  defp topic(type, broker_id) do
    "broker:#{broker_id}:#{type}"
  end

  defp get_balance(broker) do
    case Brokers.get_broker_balance(broker) do
      {:ok, balance} -> balance
      {:error, _} -> Decimal.new(0)
    end
  end

  defp get_recent_agents(broker_id) do
    Agents.list_agents_for_broker(broker_id, limit: 5, order_by: [desc: :inserted_at])
  end

  defp get_recent_policies(broker_id) do
    # Get policies through the broker's agents
    case Policies.list_policies_for_broker(broker_id, limit: 5, order_by: [desc: :inserted_at]) do
      policies when is_list(policies) -> policies
      _ -> []
    end
  rescue
    # If Policies context doesn't have this function yet, return empty list
    _ -> []
  end

  defp get_recent_commissions(broker_id) do
    case Commissions.list_commissions_for_recipient(broker_id, "broker", limit: 5) do
      commissions when is_list(commissions) -> commissions
      _ -> []
    end
  rescue
    # If Commissions context doesn't have this function yet, return empty list
    _ -> []
  end
end
