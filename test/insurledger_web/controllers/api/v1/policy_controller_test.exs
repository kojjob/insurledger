defmodule InsurLedgerWeb.Api.V1.PolicyControllerTest do
  use InsurLedgerWeb.ConnCase

  import InsurLedger.ApiFixtures

  alias InsurLedger.Repo
  alias InsurLedger.Insurance.{Insurers, Policies}

  describe "GET /api/v1/agent/policies" do
    test "returns empty list for new agent", %{conn: conn} do
      agent = active_agent_fixture()
      conn = authenticate_conn(conn, agent)

      conn = get(conn, ~p"/api/v1/agent/policies")

      assert %{
               "success" => true,
               "data" => %{
                 "policies" => [],
                 "pagination" => %{
                   "limit" => 20,
                   "offset" => 0,
                   "total" => 0
                 }
               }
             } = json_response(conn, 200)
    end

    test "returns 401 when not authenticated", %{conn: conn} do
      conn = get(conn, ~p"/api/v1/agent/policies")

      assert json_response(conn, 401)
    end

    test "respects pagination parameters", %{conn: conn} do
      agent = active_agent_fixture()
      conn = authenticate_conn(conn, agent)

      conn = get(conn, ~p"/api/v1/agent/policies", %{"limit" => "10", "offset" => "5"})

      assert %{
               "success" => true,
               "data" => %{
                 "pagination" => %{
                   "limit" => 10,
                   "offset" => 5
                 }
               }
             } = json_response(conn, 200)
    end

    test "limits max pagination to 100", %{conn: conn} do
      agent = active_agent_fixture()
      conn = authenticate_conn(conn, agent)

      conn = get(conn, ~p"/api/v1/agent/policies", %{"limit" => "500"})

      assert %{
               "success" => true,
               "data" => %{
                 "pagination" => %{
                   "limit" => 100
                 }
               }
             } = json_response(conn, 200)
    end
  end

  describe "GET /api/v1/agent/policies/:id" do
    setup do
      agent = active_agent_fixture()

      # Create an insurer for policy creation
      {:ok, insurer} =
        Insurers.create_insurer(%{
          name: "Test Insurance Co",
          code: "TEST#{:rand.uniform(10000)}",
          country: "GH",
          status: :active,
          supported_products: ["motor", "health"],
          commission_structure: %{
            "motor" => %{"agent" => 10, "broker" => 2},
            "health" => %{"agent" => 12, "broker" => 3}
          }
        })

      {:ok, agent: agent, insurer: insurer}
    end

    test "returns policy details for valid ID", %{conn: conn, agent: agent, insurer: insurer} do
      conn = authenticate_conn(conn, agent)

      # Create a policy
      {:ok, policy} =
        Policies.create_policy(agent, insurer, %{
          policy_type: :motor,
          customer_name: "Test Customer",
          customer_phone: "+233244123456",
          premium_amount: 100_000,
          sum_insured: 5_000_000,
          currency: "GHS",
          cover_start_date: Date.utc_today(),
          cover_end_date: Date.add(Date.utc_today(), 365)
        })

      conn = get(conn, ~p"/api/v1/agent/policies/#{policy.id}")

      assert %{
               "success" => true,
               "data" => %{
                 "policy" => %{
                   "id" => policy_id,
                   "status" => "draft",
                   "customer_name" => "Test Customer"
                 }
               }
             } = json_response(conn, 200)

      assert policy_id == policy.id
    end

    test "returns 404 for non-existent policy", %{conn: conn, agent: agent} do
      conn = authenticate_conn(conn, agent)

      conn = get(conn, ~p"/api/v1/agent/policies/#{Ecto.UUID.generate()}")

      assert json_response(conn, 404)
    end

    test "returns 404 when accessing another agent's policy", %{conn: conn, insurer: insurer} do
      agent1 = active_agent_fixture()
      agent2 = active_agent_fixture()

      # Create policy for agent1
      {:ok, policy} =
        Policies.create_policy(agent1, insurer, %{
          policy_type: :motor,
          customer_name: "Test Customer",
          customer_phone: "+233244123456",
          premium_amount: 100_000,
          sum_insured: 5_000_000,
          currency: "GHS",
          cover_start_date: Date.utc_today(),
          cover_end_date: Date.add(Date.utc_today(), 365)
        })

      # Authenticate as agent2 and try to access agent1's policy
      conn = authenticate_conn(conn, agent2)

      conn = get(conn, ~p"/api/v1/agent/policies/#{policy.id}")

      assert json_response(conn, 404)
    end

    test "returns 401 when not authenticated", %{conn: conn} do
      conn = get(conn, ~p"/api/v1/agent/policies/#{Ecto.UUID.generate()}")

      assert json_response(conn, 401)
    end
  end

  describe "POST /api/v1/agent/policies" do
    setup do
      agent = active_agent_fixture()

      {:ok, insurer} =
        Insurers.create_insurer(%{
          name: "Create Test Insurance",
          code: "CTEST#{:rand.uniform(10000)}",
          country: "GH",
          status: :active,
          supported_products: ["motor", "health", "life", "property", "travel"],
          commission_structure: %{
            "motor" => %{"agent" => 10, "broker" => 2},
            "health" => %{"agent" => 12, "broker" => 3},
            "life" => %{"agent" => 15, "broker" => 3},
            "property" => %{"agent" => 8, "broker" => 2},
            "travel" => %{"agent" => 12, "broker" => 2}
          }
        })

      {:ok, agent: agent, insurer: insurer}
    end

    test "creates policy with valid params", %{conn: conn, agent: agent, insurer: insurer} do
      conn = authenticate_conn(conn, agent)

      params = %{
        "insurer_id" => insurer.id,
        "policy_type" => "motor",
        "customer_name" => "John Doe",
        "customer_phone" => "+233244123456",
        "premium_amount" => 100_000,
        "sum_insured" => 5_000_000,
        "currency" => "GHS",
        "cover_start_date" => Date.to_iso8601(Date.utc_today()),
        "cover_end_date" => Date.to_iso8601(Date.add(Date.utc_today(), 365)),
        "policy_data" => %{
          "vehicle_registration" => "GH-1234-24",
          "vehicle_make" => "Toyota"
        }
      }

      conn = post(conn, ~p"/api/v1/agent/policies", params)

      assert %{
               "success" => true,
               "message" => message,
               "data" => %{
                 "policy" => %{
                   "id" => _policy_id,
                   "status" => "draft",
                   "customer_name" => "John Doe"
                 }
               }
             } = json_response(conn, 201)

      assert message =~ "created" or message =~ "success"
    end

    test "returns error with missing required fields", %{conn: conn, agent: agent, insurer: insurer} do
      conn = authenticate_conn(conn, agent)

      # Missing customer_name, premium_amount, etc.
      params = %{
        "insurer_id" => insurer.id,
        "policy_type" => "motor"
      }

      conn = post(conn, ~p"/api/v1/agent/policies", params)

      assert %{"success" => false} = json_response(conn, 422)
    end

    test "returns error with invalid insurer_id", %{conn: conn, agent: agent} do
      conn = authenticate_conn(conn, agent)

      params = %{
        "insurer_id" => Ecto.UUID.generate(),
        "policy_type" => "motor",
        "customer_name" => "John Doe",
        "customer_phone" => "+233244123456",
        "premium_amount" => 100_000,
        "sum_insured" => 5_000_000,
        "currency" => "GHS",
        "cover_start_date" => Date.to_iso8601(Date.utc_today()),
        "cover_end_date" => Date.to_iso8601(Date.add(Date.utc_today(), 365))
      }

      conn = post(conn, ~p"/api/v1/agent/policies", params)

      assert json_response(conn, 404)
    end

    test "returns 401 when not authenticated", %{conn: conn, insurer: insurer} do
      params = %{
        "insurer_id" => insurer.id,
        "policy_type" => "motor"
      }

      conn = post(conn, ~p"/api/v1/agent/policies", params)

      assert json_response(conn, 401)
    end
  end

  describe "PATCH /api/v1/agent/policies/:id" do
    setup do
      agent = active_agent_fixture()

      {:ok, insurer} =
        Insurers.create_insurer(%{
          name: "Update Test Insurance",
          code: "UTEST#{:rand.uniform(10000)}",
          country: "GH",
          status: :active,
          supported_products: ["motor", "health"],
          commission_structure: %{
            "motor" => %{"agent" => 10, "broker" => 2},
            "health" => %{"agent" => 12, "broker" => 3}
          }
        })

      {:ok, policy} =
        Policies.create_policy(agent, insurer, %{
          policy_type: :motor,
          customer_name: "Original Name",
          customer_phone: "+233244123456",
          premium_amount: 100_000,
          sum_insured: 5_000_000,
          currency: "GHS",
          cover_start_date: Date.utc_today(),
          cover_end_date: Date.add(Date.utc_today(), 365)
        })

      {:ok, agent: agent, insurer: insurer, policy: policy}
    end

    test "updates draft policy with valid params", %{conn: conn, agent: agent, policy: policy} do
      conn = authenticate_conn(conn, agent)

      update_params = %{
        "customer_name" => "Updated Name",
        "customer_email" => "updated@example.com"
      }

      conn = patch(conn, ~p"/api/v1/agent/policies/#{policy.id}", update_params)

      assert %{
               "success" => true,
               "message" => message,
               "data" => %{
                 "policy" => %{
                   "customer_name" => "Updated Name"
                 }
               }
             } = json_response(conn, 200)

      assert message =~ "updated" or message =~ "success"
    end

    test "returns 404 for non-existent policy", %{conn: conn, agent: agent} do
      conn = authenticate_conn(conn, agent)

      conn = patch(conn, ~p"/api/v1/agent/policies/#{Ecto.UUID.generate()}", %{"customer_name" => "Test"})

      assert json_response(conn, 404)
    end

    test "returns 401 when not authenticated", %{conn: conn, policy: policy} do
      conn = patch(conn, ~p"/api/v1/agent/policies/#{policy.id}", %{"customer_name" => "Test"})

      assert json_response(conn, 401)
    end
  end

  describe "POST /api/v1/agent/policies/:id/payment" do
    setup do
      agent = active_agent_fixture()

      {:ok, insurer} =
        Insurers.create_insurer(%{
          name: "Payment Test Insurance",
          code: "PTEST#{:rand.uniform(10000)}",
          country: "GH",
          status: :active,
          supported_products: ["motor", "health"],
          commission_structure: %{
            "motor" => %{"agent" => 10, "broker" => 2},
            "health" => %{"agent" => 12, "broker" => 3}
          }
        })

      {:ok, policy} =
        Policies.create_policy(agent, insurer, %{
          policy_type: :motor,
          customer_name: "Payment Customer",
          customer_phone: "+233244123456",
          premium_amount: 100_000,
          sum_insured: 5_000_000,
          currency: "GHS",
          cover_start_date: Date.utc_today(),
          cover_end_date: Date.add(Date.utc_today(), 365)
        })

      {:ok, agent: agent, insurer: insurer, policy: policy}
    end

    test "initiates payment for draft policy", %{conn: conn, agent: agent, policy: policy} do
      conn = authenticate_conn(conn, agent)

      conn = post(conn, ~p"/api/v1/agent/policies/#{policy.id}/payment")

      assert %{
               "success" => true,
               "message" => message,
               "data" => %{
                 "policy" => %{
                   "status" => "pending_payment"
                 },
                 "payment" => %{
                   "reference" => reference,
                   "authorization_url" => authorization_url
                 }
               }
             } = json_response(conn, 200)

      assert message =~ "Payment" or message =~ "payment"
      assert is_binary(reference)
      assert is_binary(authorization_url)
    end

    test "returns 404 for non-existent policy", %{conn: conn, agent: agent} do
      conn = authenticate_conn(conn, agent)

      conn = post(conn, ~p"/api/v1/agent/policies/#{Ecto.UUID.generate()}/payment")

      assert json_response(conn, 404)
    end

    test "returns 401 when not authenticated", %{conn: conn, policy: policy} do
      conn = post(conn, ~p"/api/v1/agent/policies/#{policy.id}/payment")

      assert json_response(conn, 401)
    end
  end
end
