defmodule InsurLedgerWeb.Api.V1.DashboardControllerTest do
  use InsurLedgerWeb.ConnCase

  import InsurLedger.ApiFixtures

  describe "GET /api/v1/agent/dashboard" do
    test "returns dashboard data for authenticated agent", %{conn: conn} do
      agent = active_agent_fixture()
      conn = authenticate_conn(conn, agent)

      conn = get(conn, ~p"/api/v1/agent/dashboard")

      assert %{
               "success" => true,
               "data" => %{
                 "agent" => agent_data,
                 "stats" => stats,
                 "balance" => balance,
                 "recent_policies" => recent_policies,
                 "recent_commissions" => recent_commissions
               }
             } = json_response(conn, 200)

      assert is_map(agent_data)
      assert is_map(stats)
      assert is_integer(balance) or is_float(balance) or balance == 0
      assert is_list(recent_policies)
      assert is_list(recent_commissions)
    end

    test "returns agent info with status and kyc_status", %{conn: conn} do
      agent = active_agent_fixture()
      conn = authenticate_conn(conn, agent)

      conn = get(conn, ~p"/api/v1/agent/dashboard")

      assert %{
               "success" => true,
               "data" => %{
                 "agent" => %{
                   "id" => _id,
                   "full_name" => _full_name,
                   "status" => status,
                   "kyc_status" => _kyc_status
                 }
               }
             } = json_response(conn, 200)

      assert status == "active"
    end

    test "returns statistics with policy counts", %{conn: conn} do
      agent = active_agent_fixture()
      conn = authenticate_conn(conn, agent)

      conn = get(conn, ~p"/api/v1/agent/dashboard")

      assert %{
               "success" => true,
               "data" => %{
                 "stats" => %{
                   "policies_count" => policies_count,
                   "active_policies_count" => active_policies_count
                 }
               }
             } = json_response(conn, 200)

      assert is_integer(policies_count)
      assert is_integer(active_policies_count)
      # New agent should have 0 policies
      assert policies_count == 0
      assert active_policies_count == 0
    end

    test "returns formatted balance", %{conn: conn} do
      agent = active_agent_fixture()
      conn = authenticate_conn(conn, agent)

      conn = get(conn, ~p"/api/v1/agent/dashboard")

      response = json_response(conn, 200)

      assert response["success"] == true
      assert Map.has_key?(response["data"], "balance")

      # Balance should be 0 for new agent
      assert response["data"]["balance"] == 0
    end

    test "returns empty lists for new agent", %{conn: conn} do
      agent = active_agent_fixture()
      conn = authenticate_conn(conn, agent)

      conn = get(conn, ~p"/api/v1/agent/dashboard")

      assert %{
               "success" => true,
               "data" => %{
                 "recent_policies" => [],
                 "recent_commissions" => []
               }
             } = json_response(conn, 200)
    end

    test "returns 401 when not authenticated", %{conn: conn} do
      conn = get(conn, ~p"/api/v1/agent/dashboard")

      assert json_response(conn, 401)
    end

    test "includes broker information", %{conn: conn} do
      agent = active_agent_fixture()
      conn = authenticate_conn(conn, agent)

      conn = get(conn, ~p"/api/v1/agent/dashboard")

      response = json_response(conn, 200)
      agent_data = response["data"]["agent"]

      # Agent should have broker_name field (even if nil for independent agents)
      assert Map.has_key?(agent_data, "broker_name")
    end
  end
end
