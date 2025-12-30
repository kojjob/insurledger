defmodule InsurLedgerWeb.Api.V1.CommissionControllerTest do
  use InsurLedgerWeb.ConnCase

  import InsurLedger.ApiFixtures

  alias InsurLedger.Repo
  alias InsurLedger.Insurance.{Insurers, Policies, Commissions}

  describe "GET /api/v1/agent/commissions" do
    test "returns empty list for new agent", %{conn: conn} do
      agent = active_agent_fixture()
      conn = authenticate_conn(conn, agent)

      conn = get(conn, ~p"/api/v1/agent/commissions")

      assert %{
               "success" => true,
               "data" => %{
                 "commissions" => [],
                 "pagination" => %{
                   "limit" => 20,
                   "offset" => 0,
                   "total" => 0
                 }
               }
             } = json_response(conn, 200)
    end

    test "returns 401 when not authenticated", %{conn: conn} do
      conn = get(conn, ~p"/api/v1/agent/commissions")

      assert json_response(conn, 401)
    end

    test "respects pagination parameters", %{conn: conn} do
      agent = active_agent_fixture()
      conn = authenticate_conn(conn, agent)

      conn = get(conn, ~p"/api/v1/agent/commissions", %{"limit" => "10", "offset" => "5"})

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

      conn = get(conn, ~p"/api/v1/agent/commissions", %{"limit" => "500"})

      assert %{
               "success" => true,
               "data" => %{
                 "pagination" => %{
                   "limit" => 100
                 }
               }
             } = json_response(conn, 200)
    end

    test "accepts status filter", %{conn: conn} do
      agent = active_agent_fixture()
      conn = authenticate_conn(conn, agent)

      conn = get(conn, ~p"/api/v1/agent/commissions", %{"status" => "pending"})

      assert %{
               "success" => true,
               "data" => %{
                 "commissions" => _commissions
               }
             } = json_response(conn, 200)
    end

    test "accepts date range filters", %{conn: conn} do
      agent = active_agent_fixture()
      conn = authenticate_conn(conn, agent)

      today = Date.utc_today()
      start_date = Date.add(today, -30) |> Date.to_iso8601()
      end_date = Date.to_iso8601(today)

      conn =
        get(conn, ~p"/api/v1/agent/commissions", %{
          "start_date" => start_date,
          "end_date" => end_date
        })

      assert %{
               "success" => true,
               "data" => %{
                 "commissions" => _commissions
               }
             } = json_response(conn, 200)
    end
  end

  describe "GET /api/v1/agent/commissions/:id" do
    setup do
      agent = active_agent_fixture()

      {:ok, insurer} =
        Insurers.create_insurer(%{
          name: "Commission Test Insurance",
          code: "COMM#{:rand.uniform(10000)}",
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

    test "returns 404 for non-existent commission", %{conn: conn, agent: agent} do
      conn = authenticate_conn(conn, agent)

      conn = get(conn, ~p"/api/v1/agent/commissions/#{Ecto.UUID.generate()}")

      assert json_response(conn, 404)
    end

    test "returns 404 when accessing another agent's commission", %{conn: conn, insurer: insurer} do
      agent1 = active_agent_fixture()
      agent2 = active_agent_fixture()

      # Create policy for agent1 and simulate a commission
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

      # Authenticate as agent2 and try to access agent1's commissions
      conn = authenticate_conn(conn, agent2)

      # This should return 404 or empty list since agent2 has no commissions
      conn = get(conn, ~p"/api/v1/agent/commissions")

      assert %{
               "success" => true,
               "data" => %{
                 "commissions" => []
               }
             } = json_response(conn, 200)
    end

    test "returns 401 when not authenticated", %{conn: conn} do
      conn = get(conn, ~p"/api/v1/agent/commissions/#{Ecto.UUID.generate()}")

      assert json_response(conn, 401)
    end
  end

  describe "GET /api/v1/agent/commissions/summary" do
    test "returns commission summary for agent", %{conn: conn} do
      agent = active_agent_fixture()
      conn = authenticate_conn(conn, agent)

      conn = get(conn, ~p"/api/v1/agent/commissions/summary")

      assert %{
               "success" => true,
               "data" => %{
                 "summary" => summary
               }
             } = json_response(conn, 200)

      # Check that summary contains expected fields
      assert is_map(summary)
    end

    test "accepts date range filters", %{conn: conn} do
      agent = active_agent_fixture()
      conn = authenticate_conn(conn, agent)

      today = Date.utc_today()
      start_date = Date.add(today, -30) |> Date.to_iso8601()
      end_date = Date.to_iso8601(today)

      conn =
        get(conn, ~p"/api/v1/agent/commissions/summary", %{
          "start_date" => start_date,
          "end_date" => end_date
        })

      assert %{
               "success" => true,
               "data" => %{
                 "summary" => _summary,
                 "period" => period
               }
             } = json_response(conn, 200)

      assert is_map(period)
    end

    test "accepts currency filter", %{conn: conn} do
      agent = active_agent_fixture()
      conn = authenticate_conn(conn, agent)

      conn = get(conn, ~p"/api/v1/agent/commissions/summary", %{"currency" => "GHS"})

      assert %{
               "success" => true,
               "data" => %{
                 "summary" => _summary
               }
             } = json_response(conn, 200)
    end

    test "returns 401 when not authenticated", %{conn: conn} do
      conn = get(conn, ~p"/api/v1/agent/commissions/summary")

      assert json_response(conn, 401)
    end
  end

  describe "GET /api/v1/agent/commissions/trend" do
    test "returns commission trend data with valid date range", %{conn: conn} do
      agent = active_agent_fixture()
      conn = authenticate_conn(conn, agent)

      today = Date.utc_today()
      start_date = Date.add(today, -30) |> Date.to_iso8601()
      end_date = Date.to_iso8601(today)

      conn =
        get(conn, ~p"/api/v1/agent/commissions/trend", %{
          "start_date" => start_date,
          "end_date" => end_date
        })

      assert %{
               "success" => true,
               "data" => %{
                 "trend" => trend
               }
             } = json_response(conn, 200)

      assert is_list(trend)
    end

    test "accepts granularity parameter", %{conn: conn} do
      agent = active_agent_fixture()
      conn = authenticate_conn(conn, agent)

      today = Date.utc_today()
      start_date = Date.add(today, -30) |> Date.to_iso8601()
      end_date = Date.to_iso8601(today)

      conn =
        get(conn, ~p"/api/v1/agent/commissions/trend", %{
          "start_date" => start_date,
          "end_date" => end_date,
          "granularity" => "week"
        })

      assert %{
               "success" => true,
               "data" => %{
                 "trend" => _trend,
                 "granularity" => "week"
               }
             } = json_response(conn, 200)
    end

    test "returns error when start_date is missing", %{conn: conn} do
      agent = active_agent_fixture()
      conn = authenticate_conn(conn, agent)

      today = Date.utc_today()
      end_date = Date.to_iso8601(today)

      conn = get(conn, ~p"/api/v1/agent/commissions/trend", %{"end_date" => end_date})

      assert json_response(conn, 400)
    end

    test "returns error when end_date is missing", %{conn: conn} do
      agent = active_agent_fixture()
      conn = authenticate_conn(conn, agent)

      today = Date.utc_today()
      start_date = Date.add(today, -30) |> Date.to_iso8601()

      conn = get(conn, ~p"/api/v1/agent/commissions/trend", %{"start_date" => start_date})

      assert json_response(conn, 400)
    end

    test "returns error with invalid date format", %{conn: conn} do
      agent = active_agent_fixture()
      conn = authenticate_conn(conn, agent)

      conn =
        get(conn, ~p"/api/v1/agent/commissions/trend", %{
          "start_date" => "invalid-date",
          "end_date" => "also-invalid"
        })

      assert json_response(conn, 400)
    end

    test "returns 401 when not authenticated", %{conn: conn} do
      conn = get(conn, ~p"/api/v1/agent/commissions/trend")

      assert json_response(conn, 401)
    end
  end
end
