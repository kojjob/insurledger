defmodule InsurLedgerWeb.Api.V1.KYCControllerTest do
  use InsurLedgerWeb.ConnCase

  import InsurLedger.ApiFixtures

  alias InsurLedger.Repo
  alias InsurLedger.Insurance.Agent

  describe "POST /api/v1/agent/kyc/initiate" do
    test "initiates KYC verification with valid params", %{conn: conn} do
      # Use a fresh agent (not active) that has pending_kyc status
      agent = agent_fixture()
      conn = authenticate_conn(conn, agent)

      params = %{
        "id_type" => "national_id",
        "id_number" => "GHA-123456789-0"
      }

      conn = post(conn, ~p"/api/v1/agent/kyc/initiate", params)

      assert %{
               "success" => true,
               "message" => message,
               "data" => %{
                 "kyc_reference" => kyc_reference,
                 "status" => "pending"
               }
             } = json_response(conn, 200)

      assert message =~ "KYC" or message =~ "verification"
      assert is_binary(kyc_reference)
      assert String.starts_with?(kyc_reference, "KYC_")
    end

    test "accepts passport as ID type", %{conn: conn} do
      agent = agent_fixture()
      conn = authenticate_conn(conn, agent)

      params = %{
        "id_type" => "passport",
        "id_number" => "AB1234567"
      }

      conn = post(conn, ~p"/api/v1/agent/kyc/initiate", params)

      assert %{"success" => true} = json_response(conn, 200)
    end

    test "accepts drivers_license as ID type", %{conn: conn} do
      agent = agent_fixture()
      conn = authenticate_conn(conn, agent)

      params = %{
        "id_type" => "drivers_license",
        "id_number" => "DL12345678"
      }

      conn = post(conn, ~p"/api/v1/agent/kyc/initiate", params)

      assert %{"success" => true} = json_response(conn, 200)
    end

    test "accepts voter_id as ID type", %{conn: conn} do
      agent = agent_fixture()
      conn = authenticate_conn(conn, agent)

      params = %{
        "id_type" => "voter_id",
        "id_number" => "VR12345678"
      }

      conn = post(conn, ~p"/api/v1/agent/kyc/initiate", params)

      assert %{"success" => true} = json_response(conn, 200)
    end

    test "accepts optional selfie_reference", %{conn: conn} do
      agent = agent_fixture()
      conn = authenticate_conn(conn, agent)

      params = %{
        "id_type" => "national_id",
        "id_number" => "GHA-123456789-0",
        "selfie_reference" => "smile-identity-ref-123"
      }

      conn = post(conn, ~p"/api/v1/agent/kyc/initiate", params)

      assert %{"success" => true} = json_response(conn, 200)
    end

    test "returns error when id_type is missing", %{conn: conn} do
      agent = agent_fixture()
      conn = authenticate_conn(conn, agent)

      params = %{
        "id_number" => "GHA-123456789-0"
      }

      conn = post(conn, ~p"/api/v1/agent/kyc/initiate", params)

      assert %{
               "success" => false,
               "error" => %{"message" => message}
             } = json_response(conn, 400)

      assert message =~ "ID type" or message =~ "id_type"
    end

    test "returns error when id_type is invalid", %{conn: conn} do
      agent = agent_fixture()
      conn = authenticate_conn(conn, agent)

      params = %{
        "id_type" => "invalid_type",
        "id_number" => "GHA-123456789-0"
      }

      conn = post(conn, ~p"/api/v1/agent/kyc/initiate", params)

      assert %{
               "success" => false,
               "error" => %{"message" => message}
             } = json_response(conn, 400)

      assert message =~ "Invalid ID type" or message =~ "id_type"
    end

    test "returns error when id_number is missing", %{conn: conn} do
      agent = agent_fixture()
      conn = authenticate_conn(conn, agent)

      params = %{
        "id_type" => "national_id"
      }

      conn = post(conn, ~p"/api/v1/agent/kyc/initiate", params)

      assert %{
               "success" => false,
               "error" => %{"message" => message}
             } = json_response(conn, 400)

      assert message =~ "ID number" or message =~ "id_number"
    end

    test "returns error when id_number is too short", %{conn: conn} do
      agent = agent_fixture()
      conn = authenticate_conn(conn, agent)

      params = %{
        "id_type" => "national_id",
        "id_number" => "123"
      }

      conn = post(conn, ~p"/api/v1/agent/kyc/initiate", params)

      assert %{
               "success" => false,
               "error" => %{"message" => message}
             } = json_response(conn, 400)

      assert message =~ "at least 5 characters"
    end

    test "returns error when agent is already verified", %{conn: conn} do
      # Create an active agent (KYC verified)
      agent = active_agent_fixture()

      # Manually update to verified kyc_status
      {:ok, verified_agent} =
        agent
        |> Ecto.Changeset.change(%{kyc_status: :verified})
        |> Repo.update()

      conn = authenticate_conn(conn, verified_agent)

      params = %{
        "id_type" => "national_id",
        "id_number" => "GHA-123456789-0"
      }

      conn = post(conn, ~p"/api/v1/agent/kyc/initiate", params)

      # Should return 409 Conflict as already verified
      response = json_response(conn, 409)
      assert response["success"] == false
      assert response["error"]["type"] == "already_verified"
    end

    test "returns 401 when not authenticated", %{conn: conn} do
      params = %{
        "id_type" => "national_id",
        "id_number" => "GHA-123456789-0"
      }

      conn = post(conn, ~p"/api/v1/agent/kyc/initiate", params)

      assert json_response(conn, 401)
    end
  end

  describe "GET /api/v1/agent/kyc/status" do
    test "returns KYC status for agent", %{conn: conn} do
      agent = active_agent_fixture()
      conn = authenticate_conn(conn, agent)

      conn = get(conn, ~p"/api/v1/agent/kyc/status")

      assert %{
               "success" => true,
               "data" => data
             } = json_response(conn, 200)

      assert Map.has_key?(data, "kyc_status") or Map.has_key?(data, "status")
    end

    test "includes agent status info", %{conn: conn} do
      agent = active_agent_fixture()
      conn = authenticate_conn(conn, agent)

      conn = get(conn, ~p"/api/v1/agent/kyc/status")

      assert %{
               "success" => true,
               "data" => data
             } = json_response(conn, 200)

      # Should include some status information
      assert is_map(data)
    end

    test "returns 401 when not authenticated", %{conn: conn} do
      conn = get(conn, ~p"/api/v1/agent/kyc/status")

      assert json_response(conn, 401)
    end
  end
end
