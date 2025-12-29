defmodule InsurLedger.InsuranceFixtures do
  @moduledoc """
  Test fixtures for the Insurance context.

  Provides factory functions for creating test brokers, agents, insurers,
  policies, and policy payments with valid data.
  """

  alias InsurLedger.Repo
  alias InsurLedger.Insurance.Broker
  alias InsurLedger.Insurance.Agent
  alias InsurLedger.Insurance.Insurer
  alias InsurLedger.Insurance.Policy
  alias InsurLedger.Insurance.PolicyPayment
  alias InsurLedger.Insurance.Brokers
  alias InsurLedger.Insurance.Agents
  alias InsurLedger.Insurance.Insurers
  alias InsurLedger.Insurance.Policies
  alias InsurLedger.AccountsFixtures

  # ============================================================================
  # Broker Fixtures
  # ============================================================================

  @doc """
  Creates a broker with valid data.

  ## Options
    * `:business_name` - Override business name
    * `:contact_phone` - Override contact phone
    * `:contact_email` - Override contact email
    * `:owner_id` - Specify owner user ID (creates one if not provided)
    * `:preferred_currency` - Override currency (default: "GHS")

  ## Examples

      broker = broker_fixture()
      broker = broker_fixture(business_name: "Acme Insurance Brokers")
  """
  def broker_fixture(attrs \\ %{}) do
    unique_num = System.unique_integer([:positive])

    # Create owner user if not provided
    owner_id = Map.get(attrs, :owner_id) || AccountsFixtures.active_user_fixture().id

    default_attrs = %{
      owner_id: owner_id,
      business_name: "Test Broker #{unique_num}",
      contact_phone: "+233#{200_000_000 + rem(unique_num, 100_000_000)}",
      contact_email: "broker#{unique_num}@test.com",
      preferred_currency: "GHS"
    }

    merged_attrs = Map.merge(default_attrs, attrs)

    {:ok, broker} = Brokers.create_broker(merged_attrs)
    broker
  end

  @doc """
  Creates an active broker (verified).
  """
  def active_broker_fixture(attrs \\ %{}) do
    broker = broker_fixture(attrs)

    broker
    |> Broker.activate_changeset()
    |> Repo.update!()
  end

  # ============================================================================
  # Agent Fixtures
  # ============================================================================

  @doc """
  Creates an agent with valid data.

  ## Options
    * `:broker_id` - Specify broker ID (creates one if not provided)
    * `:user_id` - Specify user ID (creates one if not provided)
    * `:first_name` - Override first name
    * `:last_name` - Override last name
    * `:phone` - Override phone number
    * `:email` - Override email
    * `:commission_rate` - Override commission rate (default: 15.00)

  ## Examples

      agent = agent_fixture()
      agent = agent_fixture(broker_id: some_broker.id)
  """
  def agent_fixture(attrs \\ %{}) do
    unique_num = System.unique_integer([:positive])

    # Create broker if not provided
    broker_id = Map.get(attrs, :broker_id) || broker_fixture().id

    # Create user if not provided
    user_id = Map.get(attrs, :user_id) || AccountsFixtures.active_user_fixture().id

    default_attrs = %{
      broker_id: broker_id,
      user_id: user_id,
      first_name: "Agent",
      last_name: "Test#{unique_num}",
      phone: "+233#{240_000_000 + rem(unique_num, 100_000_000)}",
      email: "agent#{unique_num}@test.com",
      commission_rate: Decimal.new("15.00")
    }

    merged_attrs = Map.merge(default_attrs, attrs)

    {:ok, agent} = Agents.create_agent(merged_attrs)
    agent
  end

  @doc """
  Creates an active agent (KYC verified) under an active broker.

  This ensures the agent can sell policies by also activating the broker.
  """
  def active_agent_fixture(attrs \\ %{}) do
    # Use active broker if not provided - this is critical for policy creation
    broker_id = Map.get(attrs, :broker_id) || active_broker_fixture().id

    agent = agent_fixture(Map.put(attrs, :broker_id, broker_id))

    agent
    |> Agent.activate_changeset()
    |> Repo.update!()
  end

  # ============================================================================
  # Insurer Fixtures
  # ============================================================================

  @doc """
  Creates an insurer with valid data.

  ## Options
    * `:name` - Override insurer name
    * `:code` - Override insurer code
    * `:country` - Override country (default: "GH")
    * `:supported_products` - Override supported products list
    * `:commission_structure` - Override commission structure

  ## Examples

      insurer = insurer_fixture()
      insurer = insurer_fixture(name: "Enterprise Insurance", code: "ENT")
  """
  def insurer_fixture(attrs \\ %{}) do
    unique_num = System.unique_integer([:positive])

    default_attrs = %{
      name: "Test Insurer #{unique_num}",
      code: "INS#{rem(unique_num, 10000)}",
      country: "GH",
      supported_products: ["motor", "health", "life"],
      commission_structure: %{
        "motor" => %{"agent" => 10, "broker" => 2},
        "health" => %{"agent" => 12, "broker" => 3},
        "life" => %{"agent" => 15, "broker" => 3}
      }
    }

    merged_attrs = Map.merge(default_attrs, attrs)

    {:ok, insurer} = Insurers.create_insurer(merged_attrs)
    insurer
  end

  @doc """
  Creates an active insurer.
  """
  def active_insurer_fixture(attrs \\ %{}) do
    insurer = insurer_fixture(attrs)

    insurer
    |> Insurer.activate_changeset()
    |> Repo.update!()
  end

  # ============================================================================
  # Policy Fixtures
  # ============================================================================

  @doc """
  Creates a policy with valid data.

  ## Options
    * `:agent_id` - Specify agent ID (creates one if not provided)
    * `:insurer_id` - Specify insurer ID (creates one if not provided)
    * `:policy_type` - Override policy type (default: :motor)
    * `:customer_name` - Override customer name
    * `:customer_phone` - Override customer phone
    * `:premium_amount` - Override premium amount (default: 10000)
    * `:currency` - Override currency (default: "GHS")

  ## Examples

      policy = policy_fixture()
      policy = policy_fixture(agent_id: agent.id, insurer_id: insurer.id)
  """
  def policy_fixture(attrs \\ %{}) do
    unique_num = System.unique_integer([:positive])

    # Create dependencies if not provided
    agent = if Map.has_key?(attrs, :agent_id) do
      Repo.get!(Agent, attrs.agent_id) |> Repo.preload(:broker)
    else
      agent = active_agent_fixture()
      Repo.preload(agent, :broker)
    end

    insurer = if Map.has_key?(attrs, :insurer_id) do
      Repo.get!(Insurer, attrs.insurer_id)
    else
      active_insurer_fixture()
    end

    today = Date.utc_today()

    default_attrs = %{
      policy_type: :motor,
      customer_name: "Customer #{unique_num}",
      customer_phone: "+233#{250_000_000 + rem(unique_num, 100_000_000)}",
      customer_email: "customer#{unique_num}@test.com",
      premium_amount: 10000,
      sum_insured: 100_000,
      currency: "GHS",
      cover_start_date: today,
      cover_end_date: Date.add(today, 365),
      agent_commission_rate: Decimal.new("15.00"),
      broker_commission_rate: Decimal.new("2.00"),
      policy_data: %{
        "vehicle_registration" => "GR-1234-#{unique_num}",
        "vehicle_make" => "Toyota",
        "vehicle_model" => "Corolla"
      }
    }

    merged_attrs = Map.merge(default_attrs, Map.drop(attrs, [:agent_id, :insurer_id]))

    {:ok, policy} = Policies.create_policy(agent, insurer, merged_attrs)
    policy
  end

  @doc """
  Creates a policy in pending_payment status.
  """
  def pending_payment_policy_fixture(attrs \\ %{}) do
    policy = policy_fixture(attrs)

    policy
    |> Policy.submit_changeset()
    |> Repo.update!()
  end

  # ============================================================================
  # Policy Payment Fixtures
  # ============================================================================

  @doc """
  Creates a policy payment with valid data.

  This is a direct creation function for testing purposes.
  For production use, prefer PolicyPayments.initialize_payment/2.

  ## Options
    * `:policy_id` - Specify policy ID (creates one if not provided)
    * `:amount` - Override amount (default: 10000)
    * `:currency` - Override currency (default: "GHS")
    * `:paystack_reference` - Override reference
    * `:status` - Override status (default: :pending)

  ## Examples

      payment = policy_payment_fixture()
      payment = policy_payment_fixture(policy_id: policy.id, amount: 50000)
  """
  def policy_payment_fixture(attrs \\ %{}) do
    unique_num = System.unique_integer([:positive])

    # Create policy if not provided
    policy_id = Map.get(attrs, :policy_id) || policy_fixture().id

    default_attrs = %{
      policy_id: policy_id,
      amount: 10000,
      currency: "GHS",
      paystack_reference: "test_ref_#{unique_num}",
      split_config: %{
        "agent" => %{"amount" => 1500, "subaccount" => nil},
        "broker" => %{"amount" => 200, "subaccount" => nil},
        "platform" => %{"amount" => 200},
        "insurer" => %{"amount" => 8100}
      },
      agent_commission_amount: 1500,
      broker_commission_amount: 200,
      platform_fee_amount: 200,
      insurer_amount: 8100,
      customer_email: "customer@test.com",
      customer_phone: "+233244123456",
      customer_name: "Test Customer"
    }

    merged_attrs = Map.merge(default_attrs, attrs)

    {:ok, payment} =
      %PolicyPayment{}
      |> PolicyPayment.create_changeset(merged_attrs)
      |> Repo.insert()

    payment
  end

  @doc """
  Creates a successful policy payment.
  """
  def successful_payment_fixture(attrs \\ %{}) do
    payment = policy_payment_fixture(attrs)

    payment
    |> PolicyPayment.success_changeset(%{
      paystack_transaction_id: "txn_#{System.unique_integer([:positive])}",
      paystack_response: %{"status" => "success"},
      payment_method: :mobile_money
    })
    |> Repo.update!()
  end

  @doc """
  Creates a failed policy payment.
  """
  def failed_payment_fixture(attrs \\ %{}) do
    payment = policy_payment_fixture(attrs)

    payment
    |> PolicyPayment.failed_changeset("Insufficient funds", %{})
    |> Repo.update!()
  end
end
