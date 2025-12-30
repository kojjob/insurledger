defmodule InsurLedger.ApiFixtures do
  @moduledoc """
  Test fixtures for API testing.

  Provides helper functions for creating test data for
  Agent Mobile API tests.
  """

  alias InsurLedger.Repo
  alias InsurLedger.Accounts.User
  alias InsurLedger.Insurance.{Agent, Broker}

  @doc """
  Creates a verified user for testing.
  """
  def user_fixture(attrs \\ %{}) do
    unique_phone = "+233244#{:rand.uniform(999_999) |> Integer.to_string() |> String.pad_leading(6, "0")}"

    user_attrs = %{
      phone: attrs[:phone] || unique_phone,
      pin: attrs[:pin] || "1234",
      pin_confirmation: attrs[:pin_confirmation] || "1234",
      first_name: attrs[:first_name] || "Test",
      last_name: attrs[:last_name] || "User"
    }

    {:ok, user} =
      %User{}
      |> User.registration_changeset(user_attrs)
      |> Repo.insert()

    # Verify the user
    {:ok, user} =
      user
      |> User.verification_changeset()
      |> Repo.update()

    user
  end

  @doc """
  Creates a broker for testing.
  """
  def broker_fixture(attrs \\ %{}) do
    owner = attrs[:owner] || user_fixture()

    broker_attrs = %{
      owner_id: owner.id,
      business_name: attrs[:business_name] || "Test Broker #{:rand.uniform(10000)}",
      contact_email: attrs[:contact_email] || "broker#{:rand.uniform(10000)}@test.com",
      contact_phone: attrs[:contact_phone] || "+233244#{:rand.uniform(999_999) |> Integer.to_string() |> String.pad_leading(6, "0")}",
      preferred_currency: attrs[:preferred_currency] || "GHS",
      status: attrs[:status] || :active
    }

    {:ok, broker} =
      %Broker{}
      |> Broker.create_changeset(broker_attrs)
      |> Repo.insert()

    broker
  end

  @doc """
  Creates an agent with associated user for testing.
  """
  def agent_fixture(attrs \\ %{}) do
    user = attrs[:user] || user_fixture()
    broker = attrs[:broker] || broker_fixture()

    agent_attrs = %{
      user_id: user.id,
      broker_id: broker.id,
      first_name: attrs[:first_name] || user.first_name || "Test",
      last_name: attrs[:last_name] || user.last_name || "Agent",
      phone: attrs[:phone] || user.phone,
      email: attrs[:email] || "agent#{:rand.uniform(10000)}@test.com",
      commission_rate: attrs[:commission_rate] || Decimal.new("15.00"),
      status: attrs[:status] || :pending_kyc
    }

    {:ok, agent} =
      %Agent{}
      |> Agent.create_changeset(agent_attrs)
      |> Repo.insert()

    agent
    |> Repo.preload([:user, :broker])
  end

  @doc """
  Creates an active agent (KYC verified) for testing.
  """
  def active_agent_fixture(attrs \\ %{}) do
    agent = agent_fixture(attrs)

    {:ok, agent} =
      agent
      |> Agent.activate_changeset()
      |> Repo.update()

    agent
    |> Repo.preload([:user, :broker])
  end

  @doc """
  Generates JWT tokens for an agent.
  """
  def generate_auth_tokens(agent) do
    {:ok, tokens} = InsurLedger.Guardian.generate_tokens(agent)
    tokens
  end

  @doc """
  Puts authentication headers on a connection.
  """
  def authenticate_conn(conn, agent) do
    tokens = generate_auth_tokens(agent)

    conn
    |> Plug.Conn.put_req_header("authorization", "Bearer #{tokens.access_token}")
  end
end
