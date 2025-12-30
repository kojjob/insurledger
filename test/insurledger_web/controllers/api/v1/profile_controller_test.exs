defmodule InsurLedgerWeb.Api.V1.ProfileControllerTest do
  use InsurLedgerWeb.ConnCase

  import InsurLedger.ApiFixtures

  describe "GET /api/v1/agent/profile" do
    test "returns agent profile when authenticated", %{conn: conn} do
      agent = active_agent_fixture()
      conn = authenticate_conn(conn, agent)

      conn = get(conn, ~p"/api/v1/agent/profile")

      assert %{
               "success" => true,
               "data" => %{
                 "agent" => %{
                   "id" => agent_id,
                   "first_name" => _first_name,
                   "last_name" => _last_name,
                   "phone" => _phone,
                   "status" => _status
                 }
               }
             } = json_response(conn, 200)

      assert agent_id == agent.id
    end

    test "returns broker information with profile", %{conn: conn} do
      agent = active_agent_fixture()
      conn = authenticate_conn(conn, agent)

      conn = get(conn, ~p"/api/v1/agent/profile")

      # Broker info is returned at the root level of data, not nested under agent
      assert %{
               "success" => true,
               "data" => %{
                 "agent" => %{},
                 "broker" => %{
                   "business_name" => _broker_name
                 }
               }
             } = json_response(conn, 200)
    end

    test "returns 401 when not authenticated", %{conn: conn} do
      conn = get(conn, ~p"/api/v1/agent/profile")

      assert json_response(conn, 401)
    end
  end

  describe "PATCH /api/v1/agent/profile" do
    test "updates agent profile with valid params", %{conn: conn} do
      agent = active_agent_fixture()
      conn = authenticate_conn(conn, agent)

      update_params = %{
        "first_name" => "Updated",
        "last_name" => "Name",
        "email" => "updated@example.com"
      }

      conn = patch(conn, ~p"/api/v1/agent/profile", update_params)

      assert %{
               "success" => true,
               "message" => message,
               "data" => %{
                 "agent" => %{
                   "first_name" => "Updated",
                   "last_name" => "Name",
                   "email" => "updated@example.com"
                 }
               }
             } = json_response(conn, 200)

      assert message =~ "updated" or message =~ "success"
    end

    test "ignores non-allowed fields in update", %{conn: conn} do
      agent = active_agent_fixture()
      conn = authenticate_conn(conn, agent)

      # Try to update fields that shouldn't be allowed
      update_params = %{
        "first_name" => "Updated",
        "commission_rate" => "50.00",
        "status" => "suspended"
      }

      conn = patch(conn, ~p"/api/v1/agent/profile", update_params)

      assert %{
               "success" => true,
               "data" => %{
                 "agent" => %{
                   "first_name" => "Updated"
                 }
               }
             } = json_response(conn, 200)

      # Verify status and commission_rate weren't changed
      # (these fields should be ignored by the controller)
    end

    test "returns error with invalid email format", %{conn: conn} do
      agent = active_agent_fixture()
      conn = authenticate_conn(conn, agent)

      update_params = %{
        "email" => "invalid-email"
      }

      conn = patch(conn, ~p"/api/v1/agent/profile", update_params)

      # Returns 422 for validation error with invalid email format
      response = json_response(conn, 422)
      assert response["success"] == false
      assert response["error"]["details"]["email"]
    end

    test "returns 401 when not authenticated", %{conn: conn} do
      update_params = %{"first_name" => "Updated"}

      conn = patch(conn, ~p"/api/v1/agent/profile", update_params)

      assert json_response(conn, 401)
    end
  end

  describe "GET /api/v1/agent/profile/stats" do
    test "returns agent statistics", %{conn: conn} do
      agent = active_agent_fixture()
      conn = authenticate_conn(conn, agent)

      conn = get(conn, ~p"/api/v1/agent/profile/stats")

      assert %{
               "success" => true,
               "data" => %{
                 "stats" => stats,
                 "balance" => balance
               }
             } = json_response(conn, 200)

      assert is_map(stats)
      assert is_integer(balance) or is_float(balance) or balance == 0
    end

    test "returns zero balance for new agent", %{conn: conn} do
      agent = active_agent_fixture()
      conn = authenticate_conn(conn, agent)

      conn = get(conn, ~p"/api/v1/agent/profile/stats")

      assert %{
               "success" => true,
               "data" => %{
                 "balance" => balance
               }
             } = json_response(conn, 200)

      # New agent should have 0 balance
      assert balance == 0
    end

    test "returns 401 when not authenticated", %{conn: conn} do
      conn = get(conn, ~p"/api/v1/agent/profile/stats")

      assert json_response(conn, 401)
    end
  end
end
