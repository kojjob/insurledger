defmodule InsurLedgerWeb.Api.V1.AuthControllerTest do
  use InsurLedgerWeb.ConnCase

  import InsurLedger.ApiFixtures

  alias InsurLedger.Repo
  alias InsurLedger.Insurance.{Agent, AgentInvitations}

  describe "POST /api/v1/agent/auth/register" do
    test "creates user and agent with valid params", %{conn: conn} do
      params = %{
        "phone" => "+233244123456",
        "pin" => "1234",
        "pin_confirmation" => "1234",
        "first_name" => "John",
        "last_name" => "Doe",
        "email" => "john@example.com"
      }

      conn = post(conn, ~p"/api/v1/agent/auth/register", params)

      assert %{
               "success" => true,
               "data" => %{
                 "agent" => %{"phone" => "+233244123456"},
                 "tokens" => %{
                   "access_token" => access_token,
                   "refresh_token" => refresh_token
                 }
               }
             } = json_response(conn, 201)

      assert is_binary(access_token)
      assert is_binary(refresh_token)
    end

    test "returns error with mismatched PIN confirmation", %{conn: conn} do
      params = %{
        "phone" => "+233244123456",
        "pin" => "1234",
        "pin_confirmation" => "5678",
        "first_name" => "John",
        "last_name" => "Doe"
      }

      conn = post(conn, ~p"/api/v1/agent/auth/register", params)

      assert %{"success" => false} = json_response(conn, 422)
    end

    test "returns error with invalid phone format", %{conn: conn} do
      params = %{
        "phone" => "invalid-phone",
        "pin" => "1234",
        "pin_confirmation" => "1234",
        "first_name" => "John",
        "last_name" => "Doe"
      }

      conn = post(conn, ~p"/api/v1/agent/auth/register", params)

      assert %{"success" => false} = json_response(conn, 422)
    end

    test "returns error when phone already registered", %{conn: conn} do
      # First registration
      existing_user = user_fixture(%{phone: "+233244999888"})

      params = %{
        "phone" => existing_user.phone,
        "pin" => "1234",
        "pin_confirmation" => "1234",
        "first_name" => "John",
        "last_name" => "Doe"
      }

      conn = post(conn, ~p"/api/v1/agent/auth/register", params)

      assert %{"success" => false} = json_response(conn, 422)
    end
  end

  describe "POST /api/v1/agent/auth/login" do
    test "authenticates agent with valid credentials", %{conn: conn} do
      # Create an active agent with known PIN
      user = user_fixture(%{pin: "1234", pin_confirmation: "1234"})
      agent = agent_fixture(%{user: user})

      params = %{
        "phone" => user.phone,
        "pin" => "1234",
        "device_id" => "test-device-123",
        "device_name" => "Test Device",
        "device_type" => "ios"
      }

      conn = post(conn, ~p"/api/v1/agent/auth/login", params)

      assert %{
               "success" => true,
               "data" => %{
                 "agent" => %{"id" => _agent_id},
                 "tokens" => %{
                   "access_token" => access_token,
                   "refresh_token" => refresh_token
                 }
               }
             } = json_response(conn, 200)

      assert is_binary(access_token)
      assert is_binary(refresh_token)
    end

    test "returns error with invalid PIN", %{conn: conn} do
      user = user_fixture(%{pin: "1234", pin_confirmation: "1234"})
      _agent = agent_fixture(%{user: user})

      params = %{
        "phone" => user.phone,
        "pin" => "9999"
      }

      conn = post(conn, ~p"/api/v1/agent/auth/login", params)

      assert %{
               "success" => false,
               "error" => %{"message" => message}
             } = json_response(conn, 401)

      assert message =~ "Invalid" or message =~ "invalid"
    end

    test "returns error with non-existent phone", %{conn: conn} do
      params = %{
        "phone" => "+233244000000",
        "pin" => "1234"
      }

      conn = post(conn, ~p"/api/v1/agent/auth/login", params)

      assert %{"success" => false} = json_response(conn, 401)
    end

    test "returns error when missing required fields", %{conn: conn} do
      conn = post(conn, ~p"/api/v1/agent/auth/login", %{})

      assert %{
               "success" => false,
               "error" => %{"message" => message}
             } = json_response(conn, 400)

      assert message =~ "phone" or message =~ "pin"
    end

    test "returns error when user has no agent account", %{conn: conn} do
      # Create a user without an agent
      user = user_fixture(%{pin: "1234", pin_confirmation: "1234"})

      params = %{
        "phone" => user.phone,
        "pin" => "1234"
      }

      conn = post(conn, ~p"/api/v1/agent/auth/login", params)

      assert %{"success" => false} = json_response(conn, 401)
    end
  end

  describe "POST /api/v1/agent/auth/refresh" do
    test "returns new access token with valid refresh token", %{conn: conn} do
      agent = active_agent_fixture()
      tokens = generate_auth_tokens(agent)

      params = %{
        "refresh_token" => tokens.refresh_token
      }

      conn = post(conn, ~p"/api/v1/agent/auth/refresh", params)

      assert %{
               "success" => true,
               "data" => %{
                 "access_token" => new_access_token
               }
             } = json_response(conn, 200)

      assert is_binary(new_access_token)
      assert new_access_token != tokens.access_token
    end

    test "returns error with invalid refresh token", %{conn: conn} do
      params = %{
        "refresh_token" => "invalid-token"
      }

      conn = post(conn, ~p"/api/v1/agent/auth/refresh", params)

      assert %{"success" => false} = json_response(conn, 401)
    end

    test "returns error when missing refresh token", %{conn: conn} do
      conn = post(conn, ~p"/api/v1/agent/auth/refresh", %{})

      assert %{
               "success" => false,
               "error" => %{"message" => message}
             } = json_response(conn, 400)

      assert message =~ "refresh_token"
    end
  end

  describe "POST /api/v1/agent/auth/logout" do
    test "logs out authenticated agent", %{conn: conn} do
      agent = active_agent_fixture()
      conn = authenticate_conn(conn, agent)

      conn = post(conn, ~p"/api/v1/agent/auth/logout")

      assert %{
               "success" => true,
               "message" => message
             } = json_response(conn, 200)

      assert message =~ "Logged out" or message =~ "logged out"
    end

    test "returns error when not authenticated", %{conn: conn} do
      conn = post(conn, ~p"/api/v1/agent/auth/logout")

      assert json_response(conn, 401)
    end
  end

  describe "POST /api/v1/agent/auth/accept-invite" do
    setup do
      broker = broker_fixture()
      {:ok, broker: broker}
    end

    test "accepts valid invitation and creates agent", %{conn: conn, broker: broker} do
      # Create invitation
      {:ok, invitation} =
        AgentInvitations.create_invitation(broker.id, %{
          phone: "+233244567890",
          email: "invited@example.com",
          first_name: "Invited",
          last_name: "Agent",
          commission_rate: Decimal.new("12.50")
        })

      params = %{
        "token" => invitation.token,
        "pin" => "1234",
        "pin_confirmation" => "1234"
      }

      conn = post(conn, ~p"/api/v1/agent/auth/accept-invite", params)

      assert %{
               "success" => true,
               "data" => %{
                 "agent" => %{
                   "phone" => "+233244567890"
                 },
                 "tokens" => %{
                   "access_token" => access_token,
                   "refresh_token" => refresh_token
                 }
               }
             } = json_response(conn, 201)

      assert is_binary(access_token)
      assert is_binary(refresh_token)
    end

    test "returns error with invalid token", %{conn: conn} do
      params = %{
        "token" => "invalid-invitation-token",
        "pin" => "1234",
        "pin_confirmation" => "1234"
      }

      conn = post(conn, ~p"/api/v1/agent/auth/accept-invite", params)

      assert %{"success" => false} = json_response(conn, 401)
    end

    test "returns error when missing token", %{conn: conn} do
      params = %{
        "pin" => "1234",
        "pin_confirmation" => "1234"
      }

      conn = post(conn, ~p"/api/v1/agent/auth/accept-invite", params)

      assert %{
               "success" => false,
               "error" => %{"message" => message}
             } = json_response(conn, 400)

      assert message =~ "token"
    end
  end
end
