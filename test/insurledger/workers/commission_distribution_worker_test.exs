defmodule InsurLedger.Workers.CommissionDistributionWorkerTest do
  @moduledoc """
  Tests for the CommissionDistributionWorker.

  This worker distributes commissions to agents, brokers, and the platform
  after a successful payment webhook is received.
  """

  use InsurLedger.DataCase, async: false
  use Oban.Testing, repo: InsurLedger.Repo

  alias InsurLedger.Workers.CommissionDistributionWorker
  alias InsurLedger.Insurance.Commissions
  alias InsurLedger.Ledger
  alias InsurLedger.Repo

  import InsurLedger.InsuranceFixtures

  describe "perform/1" do
    setup do
      # Create a policy with all relationships
      policy = policy_fixture()

      # Create a successful payment for the policy
      payment = successful_payment_fixture(%{policy_id: policy.id})

      # Preload the policy relationships
      policy = Repo.preload(policy, [:agent, :broker, :insurer])

      %{policy: policy, payment: payment}
    end

    test "returns error when payment not found" do
      non_existent_id = Ecto.UUID.generate()

      result =
        CommissionDistributionWorker.perform(%Oban.Job{
          args: %{"payment_id" => non_existent_id}
        })

      assert {:error, :payment_not_found} = result
    end

    test "returns :ok when payment is not successful", %{policy: policy} do
      # Create a pending payment (not successful)
      payment = policy_payment_fixture(%{policy_id: policy.id})

      result =
        CommissionDistributionWorker.perform(%Oban.Job{
          args: %{"payment_id" => payment.id}
        })

      # Should return :ok to prevent retries - nothing to do
      assert :ok = result

      # No commissions should be created
      commissions = Commissions.list_commissions_for_payment(payment.id)
      assert Enum.empty?(commissions)
    end

    test "returns :ok when payment already failed", %{policy: policy} do
      # Create a failed payment
      payment = failed_payment_fixture(%{policy_id: policy.id})

      result =
        CommissionDistributionWorker.perform(%Oban.Job{
          args: %{"payment_id" => payment.id}
        })

      assert :ok = result

      # No commissions should be created
      commissions = Commissions.list_commissions_for_payment(payment.id)
      assert Enum.empty?(commissions)
    end

    test "creates commissions for successful payment without ledger accounts", %{policy: policy} do
      # Explicitly remove commission accounts from agent and broker to test the "no accounts" scenario
      # (create_agent automatically creates commission accounts, so we need to unlink them)
      agent = policy.agent
      broker = policy.broker

      agent
      |> Ecto.Changeset.change(%{commission_account_id: nil})
      |> Repo.update!()

      broker
      |> Ecto.Changeset.change(%{commission_account_id: nil})
      |> Repo.update!()

      # Create a new payment for this policy (with unlinked accounts)
      payment = successful_payment_fixture(%{policy_id: policy.id})

      # Without commission accounts set up, commissions are created but not credited
      result =
        CommissionDistributionWorker.perform(%Oban.Job{
          args: %{"payment_id" => payment.id}
        })

      assert :ok = result

      # Commissions should be created
      commissions = Commissions.list_commissions_for_payment(payment.id)
      assert length(commissions) > 0

      # But they should be skipped (not credited) due to missing accounts
      # Check that commissions still exist (the worker doesn't fail, just skips crediting)
      for commission <- commissions do
        # Without ledger accounts, commissions stay as pending
        assert commission.status == :pending
        assert commission.ledger_entry_id == nil
      end
    end

    test "distributes commissions with proper ledger accounts", %{policy: policy} do
      # Create ledger accounts for agent and broker
      agent = policy.agent
      broker = policy.broker

      {:ok, agent_account} =
        Ledger.create_account(%{
          code: "COMMISSION:agent:#{agent.id}",
          name: "Agent #{agent.id} Commission Account",
          account_type: :liability,
          currency: "GHS"
        })

      {:ok, broker_account} =
        Ledger.create_account(%{
          code: "COMMISSION:broker:#{broker.id}",
          name: "Broker #{broker.id} Commission Account",
          account_type: :liability,
          currency: "GHS"
        })

      # Update agent and broker with commission account IDs
      agent
      |> Ecto.Changeset.change(%{commission_account_id: agent_account.id})
      |> Repo.update!()

      broker
      |> Ecto.Changeset.change(%{commission_account_id: broker_account.id})
      |> Repo.update!()

      # Create a new successful payment for this policy
      payment = successful_payment_fixture(%{policy_id: policy.id})

      result =
        CommissionDistributionWorker.perform(%Oban.Job{
          args: %{"payment_id" => payment.id}
        })

      assert :ok = result

      # Verify commissions were created and credited
      commissions = Commissions.list_commissions_for_payment(payment.id)
      assert length(commissions) >= 2

      # Find agent and broker commissions
      agent_commission = Enum.find(commissions, &(&1.recipient_type == :agent))
      broker_commission = Enum.find(commissions, &(&1.recipient_type == :broker))

      # Agent commission should be credited
      assert agent_commission != nil
      assert agent_commission.status == :credited
      assert agent_commission.ledger_entry_id != nil

      # Broker commission should be credited
      assert broker_commission != nil
      assert broker_commission.status == :credited
      assert broker_commission.ledger_entry_id != nil

      # Verify ledger accounts have the correct balances
      updated_agent_account = Ledger.get_account!(agent_account.id)
      assert updated_agent_account.balance == agent_commission.amount

      updated_broker_account = Ledger.get_account!(broker_account.id)
      assert updated_broker_account.balance == broker_commission.amount
    end

    test "is idempotent - returns :ok when commissions already distributed", %{policy: policy} do
      # Create ledger accounts for agent and broker
      agent = policy.agent
      broker = policy.broker

      {:ok, agent_account} =
        Ledger.create_account(%{
          code: "COMMISSION:agent:#{agent.id}:v2",
          name: "Agent #{agent.id} Commission Account",
          account_type: :liability,
          currency: "GHS"
        })

      {:ok, broker_account} =
        Ledger.create_account(%{
          code: "COMMISSION:broker:#{broker.id}:v2",
          name: "Broker #{broker.id} Commission Account",
          account_type: :liability,
          currency: "GHS"
        })

      # Update agent and broker with commission account IDs
      agent
      |> Ecto.Changeset.change(%{commission_account_id: agent_account.id})
      |> Repo.update!()

      broker
      |> Ecto.Changeset.change(%{commission_account_id: broker_account.id})
      |> Repo.update!()

      # Create a new successful payment
      payment = successful_payment_fixture(%{policy_id: policy.id})

      # First run - should distribute commissions
      result1 =
        CommissionDistributionWorker.perform(%Oban.Job{
          args: %{"payment_id" => payment.id}
        })

      assert :ok = result1

      # Get commission count and ledger balances after first run
      commissions_after_first = Commissions.list_commissions_for_payment(payment.id)
      agent_balance_after_first = Ledger.get_account!(agent_account.id).balance

      # Second run - should be idempotent
      result2 =
        CommissionDistributionWorker.perform(%Oban.Job{
          args: %{"payment_id" => payment.id}
        })

      assert :ok = result2

      # Verify no duplicate commissions were created
      commissions_after_second = Commissions.list_commissions_for_payment(payment.id)
      assert length(commissions_after_first) == length(commissions_after_second)

      # Verify balances didn't change (no double-crediting)
      agent_balance_after_second = Ledger.get_account!(agent_account.id).balance
      assert agent_balance_after_first == agent_balance_after_second
    end

    test "handles platform commission when platform account is configured", %{policy: policy} do
      # Create platform ledger account
      {:ok, platform_account} =
        Ledger.create_account(%{
          code: "PLATFORM:commissions",
          name: "Platform Commission Account",
          account_type: :revenue,
          currency: "GHS"
        })

      # Configure platform account in application env
      original_value = Application.get_env(:insurledger, :platform_ledger_account_id)
      Application.put_env(:insurledger, :platform_ledger_account_id, platform_account.id)

      on_exit(fn ->
        if original_value do
          Application.put_env(:insurledger, :platform_ledger_account_id, original_value)
        else
          Application.delete_env(:insurledger, :platform_ledger_account_id)
        end
      end)

      # Create a new successful payment
      payment = successful_payment_fixture(%{policy_id: policy.id})

      result =
        CommissionDistributionWorker.perform(%Oban.Job{
          args: %{"payment_id" => payment.id}
        })

      assert :ok = result

      # Verify platform commission was created
      commissions = Commissions.list_commissions_for_payment(payment.id)
      platform_commission = Enum.find(commissions, &(&1.recipient_type == :platform))

      assert platform_commission != nil
      assert platform_commission.status == :credited
      assert platform_commission.ledger_entry_id != nil

      # Verify platform account balance
      updated_platform_account = Ledger.get_account!(platform_account.id)
      assert updated_platform_account.balance == platform_commission.amount
    end
  end

  describe "enqueue/1" do
    test "creates an Oban job in the commissions queue" do
      payment_id = Ecto.UUID.generate()

      assert {:ok, job} = CommissionDistributionWorker.enqueue(payment_id)

      # In testing: :manual mode, args retain atom keys (not string keys)
      assert job.args[:payment_id] == payment_id
      assert job.queue == "commissions"

      # Verify job was enqueued using Oban's testing helper
      assert_enqueued worker: CommissionDistributionWorker, args: %{payment_id: payment_id}
    end

    test "job is configured correctly" do
      payment = successful_payment_fixture()

      assert {:ok, job} = CommissionDistributionWorker.enqueue(payment.id)

      # Verify job configuration
      assert job.args[:payment_id] == payment.id
      assert job.queue == "commissions"
      assert job.max_attempts == 5
      assert job.priority == 2
    end
  end

  describe "enqueue_in/2" do
    test "creates a scheduled Oban job" do
      payment_id = Ecto.UUID.generate()
      delay_seconds = 60

      assert {:ok, job} = CommissionDistributionWorker.enqueue_in(payment_id, delay_seconds)

      # In testing: :manual mode, args retain atom keys
      assert job.args[:payment_id] == payment_id
      assert job.queue == "commissions"

      # Verify scheduled_at is set (Oban sets this before insert)
      assert job.scheduled_at != nil

      # Verify job was enqueued with schedule_in option
      assert_enqueued worker: CommissionDistributionWorker,
                      args: %{payment_id: payment_id},
                      scheduled_at: job.scheduled_at
    end

    test "scheduled_at is approximately delay_seconds in the future" do
      payment_id = Ecto.UUID.generate()
      delay_seconds = 300

      before_insert = DateTime.utc_now()
      {:ok, job} = CommissionDistributionWorker.enqueue_in(payment_id, delay_seconds)
      after_insert = DateTime.utc_now()

      # Calculate expected range
      expected_min = DateTime.add(before_insert, delay_seconds, :second)
      expected_max = DateTime.add(after_insert, delay_seconds + 1, :second)

      assert DateTime.compare(job.scheduled_at, expected_min) in [:eq, :gt]
      assert DateTime.compare(job.scheduled_at, expected_max) in [:eq, :lt]
    end
  end
end
