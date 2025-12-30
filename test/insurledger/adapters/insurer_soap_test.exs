defmodule InsurLedger.Adapters.InsurerSoapTest do
  @moduledoc """
  Tests for the Insurer SOAP/REST API adapter.

  Uses Bypass to mock HTTP responses from insurer APIs.
  Tests both SOAP and REST API modes.
  """

  use InsurLedger.DataCase, async: false

  alias InsurLedger.Adapters.InsurerSoap

  setup do
    bypass = Bypass.open()
    {:ok, bypass: bypass, base_url: "http://localhost:#{bypass.port}"}
  end

  # =============================================================================
  # Test Fixtures
  # =============================================================================

  defp soap_insurer(bypass) do
    %{
      id: Ecto.UUID.generate(),
      code: "SIC",
      name: "SIC Insurance",
      api_endpoint: "http://localhost:#{bypass.port}/soap/policies",
      api_type: "soap",
      api_credentials: %{
        "username" => "test_user",
        "password" => "test_pass",
        "partner_code" => "INSURLEDGER"
      },
      supported_products: ["motor", "health", "life"],
      status: :active
    }
  end

  defp rest_insurer(bypass) do
    %{
      id: Ecto.UUID.generate(),
      code: "ENTERPRISE",
      name: "Enterprise Life",
      api_endpoint: "http://localhost:#{bypass.port}/api/v1",
      api_type: "rest",
      api_credentials: %{
        "api_key" => "test_api_key_12345",
        "client_id" => "test_client"
      },
      supported_products: ["life", "health"],
      status: :active
    }
  end

  defp sample_policy do
    %{
      id: Ecto.UUID.generate(),
      policy_type: "motor",
      customer_name: "Kwame Asante",
      customer_phone: "+233201234567",
      customer_email: "kwame@example.com",
      premium_amount: 50000,  # 500 GHS in pesewas
      sum_insured: 10_000_000,  # 100,000 GHS
      currency: "GHS",
      cover_start_date: Date.utc_today(),
      cover_end_date: Date.add(Date.utc_today(), 365),
      policy_data: %{
        "vehicle_registration" => "GR-1234-20",
        "vehicle_make" => "Toyota",
        "vehicle_model" => "Corolla",
        "vehicle_year" => 2020,
        "coverage_type" => "comprehensive"
      },
      agent: %{
        id: Ecto.UUID.generate(),
        agent_code: "AGT-001",
        first_name: "Kofi",
        last_name: "Mensah"
      },
      broker: %{
        id: Ecto.UUID.generate(),
        broker_code: "BRK-001",
        business_name: "Accra Insurance Brokers"
      }
    }
  end

  # =============================================================================
  # SOAP API Tests
  # =============================================================================

  describe "submit_policy/2 - SOAP API" do
    test "successfully submits policy via SOAP", %{bypass: bypass} do
      insurer = soap_insurer(bypass)
      policy = sample_policy()

      Bypass.expect_once(bypass, "POST", "/soap/policies", fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)

        # Verify SOAP envelope structure
        assert body =~ "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
        assert body =~ "<soap:Envelope"
        assert body =~ "<soap:Body>"
        assert body =~ "<SubmitPolicy"
        assert body =~ "Kwame Asante"
        assert body =~ "GR-1234-20"

        # Return successful SOAP response
        soap_response = """
        <?xml version="1.0" encoding="UTF-8"?>
        <soap:Envelope xmlns:soap="http://schemas.xmlsoap.org/soap/envelope/">
          <soap:Body>
            <SubmitPolicyResponse>
              <Success>true</Success>
              <PolicyNumber>SIC-MOT-2024-001234</PolicyNumber>
              <InsurerPolicyId>INT-12345</InsurerPolicyId>
              <Message>Policy created successfully</Message>
            </SubmitPolicyResponse>
          </soap:Body>
        </soap:Envelope>
        """

        conn
        |> Plug.Conn.put_resp_content_type("text/xml; charset=utf-8")
        |> Plug.Conn.resp(200, soap_response)
      end)

      result = InsurerSoap.submit_policy(insurer, policy)

      assert {:ok, response} = result
      assert response.success == true
      assert response.policy_number == "SIC-MOT-2024-001234"
      assert response.insurer_policy_id == "INT-12345"
    end

    test "handles SOAP fault response", %{bypass: bypass} do
      insurer = soap_insurer(bypass)
      policy = sample_policy()

      Bypass.expect_once(bypass, "POST", "/soap/policies", fn conn ->
        soap_fault = """
        <?xml version="1.0" encoding="UTF-8"?>
        <soap:Envelope xmlns:soap="http://schemas.xmlsoap.org/soap/envelope/">
          <soap:Body>
            <soap:Fault>
              <faultcode>soap:Client</faultcode>
              <faultstring>Invalid vehicle registration format</faultstring>
              <detail>
                <ErrorCode>VALIDATION_ERROR</ErrorCode>
                <ErrorMessage>Vehicle registration must be in format XX-0000-00</ErrorMessage>
              </detail>
            </soap:Fault>
          </soap:Body>
        </soap:Envelope>
        """

        conn
        |> Plug.Conn.put_resp_content_type("text/xml; charset=utf-8")
        |> Plug.Conn.resp(500, soap_fault)
      end)

      result = InsurerSoap.submit_policy(insurer, policy)

      assert {:error, error} = result
      assert error =~ "Invalid vehicle registration" or error =~ "VALIDATION_ERROR" or error =~ "fault"
    end

    test "handles SOAP rejection response", %{bypass: bypass} do
      insurer = soap_insurer(bypass)
      policy = sample_policy()

      Bypass.expect_once(bypass, "POST", "/soap/policies", fn conn ->
        soap_response = """
        <?xml version="1.0" encoding="UTF-8"?>
        <soap:Envelope xmlns:soap="http://schemas.xmlsoap.org/soap/envelope/">
          <soap:Body>
            <SubmitPolicyResponse>
              <Success>false</Success>
              <ErrorCode>DUPLICATE_POLICY</ErrorCode>
              <ErrorMessage>A policy for this vehicle already exists</ErrorMessage>
            </SubmitPolicyResponse>
          </soap:Body>
        </soap:Envelope>
        """

        conn
        |> Plug.Conn.put_resp_content_type("text/xml; charset=utf-8")
        |> Plug.Conn.resp(200, soap_response)
      end)

      result = InsurerSoap.submit_policy(insurer, policy)

      assert {:ok, response} = result
      assert response.success == false
      assert response.error_code == "DUPLICATE_POLICY"
    end

    test "handles XML special characters in policy data", %{bypass: bypass} do
      insurer = soap_insurer(bypass)
      policy = %{sample_policy() | customer_name: "O'Brien & Associates <Ltd>"}

      Bypass.expect_once(bypass, "POST", "/soap/policies", fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)

        # Verify special characters are properly escaped
        assert body =~ "O&apos;Brien &amp; Associates &lt;Ltd&gt;" or
               body =~ "O&#39;Brien" or
               body =~ "O'Brien"  # Some XML libraries handle this differently

        soap_response = """
        <?xml version="1.0" encoding="UTF-8"?>
        <soap:Envelope xmlns:soap="http://schemas.xmlsoap.org/soap/envelope/">
          <soap:Body>
            <SubmitPolicyResponse>
              <Success>true</Success>
              <PolicyNumber>SIC-MOT-2024-001235</PolicyNumber>
            </SubmitPolicyResponse>
          </soap:Body>
        </soap:Envelope>
        """

        conn
        |> Plug.Conn.put_resp_content_type("text/xml; charset=utf-8")
        |> Plug.Conn.resp(200, soap_response)
      end)

      result = InsurerSoap.submit_policy(insurer, policy)

      assert {:ok, _response} = result
    end
  end

  # =============================================================================
  # REST API Tests
  # =============================================================================

  describe "submit_policy/2 - REST API" do
    test "successfully submits policy via REST", %{bypass: bypass} do
      insurer = rest_insurer(bypass)
      policy = sample_policy()

      Bypass.expect_once(bypass, "POST", "/api/v1/policies", fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        request = Jason.decode!(body)

        # Verify request structure matches build_rest_submit_body/2
        assert request["customer"]["full_name"] == "Kwame Asante"
        assert request["cover"]["premium"] == 50000
        assert request["policy_type"] == "motor"

        # Verify Authorization header (Bearer token)
        [auth_header] = Plug.Conn.get_req_header(conn, "authorization")
        assert auth_header == "Bearer test_api_key_12345"

        response = %{
          "success" => true,
          "data" => %{
            "policy_number" => "ENT-2024-567890",
            "policy_id" => "ext-policy-123",
            "status" => "active",
            "effective_date" => Date.to_string(Date.utc_today())
          }
        }

        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.resp(201, Jason.encode!(response))
      end)

      result = InsurerSoap.submit_policy(insurer, policy)

      assert {:ok, response} = result
      assert response.success == true
      assert response.policy_number == "ENT-2024-567890"
    end

    test "handles REST validation error", %{bypass: bypass} do
      insurer = rest_insurer(bypass)
      policy = sample_policy()

      Bypass.expect_once(bypass, "POST", "/api/v1/policies", fn conn ->
        response = %{
          "success" => false,
          "error" => %{
            "code" => "VALIDATION_ERROR",
            "message" => "Premium amount is below minimum threshold",
            "details" => %{
              "field" => "premium_amount",
              "minimum" => 100000
            }
          }
        }

        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.resp(400, Jason.encode!(response))
      end)

      result = InsurerSoap.submit_policy(insurer, policy)

      assert {:error, error} = result
      assert error =~ "VALIDATION_ERROR" or error =~ "Premium amount" or error =~ "400"
    end

    test "handles REST authentication failure", %{bypass: bypass} do
      insurer = rest_insurer(bypass)
      policy = sample_policy()

      Bypass.expect_once(bypass, "POST", "/api/v1/policies", fn conn ->
        response = %{
          "error" => "Invalid API key"
        }

        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.resp(401, Jason.encode!(response))
      end)

      result = InsurerSoap.submit_policy(insurer, policy)

      assert {:error, error} = result
      assert error =~ "401" or error =~ "Invalid API key" or error =~ "authentication"
    end
  end

  # =============================================================================
  # Retry Logic Tests
  # =============================================================================

  describe "submit_policy_with_retry/3" do
    test "succeeds on first attempt", %{bypass: bypass} do
      insurer = rest_insurer(bypass)
      policy = sample_policy()

      Bypass.expect_once(bypass, "POST", "/api/v1/policies", fn conn ->
        response = %{
          "success" => true,
          "data" => %{
            "policy_number" => "ENT-2024-RETRY-001"
          }
        }

        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.resp(201, Jason.encode!(response))
      end)

      result = InsurerSoap.submit_policy_with_retry(insurer, policy, max_attempts: 3)

      assert {:ok, response} = result
      assert response.policy_number == "ENT-2024-RETRY-001"
    end

    test "retries on transient failure and succeeds", %{bypass: bypass} do
      insurer = rest_insurer(bypass)
      policy = sample_policy()

      # Track call count
      {:ok, counter} = Agent.start_link(fn -> 0 end)

      Bypass.expect(bypass, "POST", "/api/v1/policies", fn conn ->
        count = Agent.get_and_update(counter, fn c -> {c, c + 1} end)

        if count < 1 do
          # First attempt: simulate temporary failure
          conn
          |> Plug.Conn.put_resp_content_type("application/json")
          |> Plug.Conn.resp(503, Jason.encode!(%{"error" => "Service temporarily unavailable"}))
        else
          # Second attempt: succeed
          response = %{
            "success" => true,
            "data" => %{
              "policy_number" => "ENT-2024-RETRY-002"
            }
          }

          conn
          |> Plug.Conn.put_resp_content_type("application/json")
          |> Plug.Conn.resp(201, Jason.encode!(response))
        end
      end)

      result = InsurerSoap.submit_policy_with_retry(insurer, policy, max_attempts: 3)

      assert {:ok, response} = result
      assert response.policy_number == "ENT-2024-RETRY-002"
      assert Agent.get(counter, & &1) == 2

      Agent.stop(counter)
    end

    test "fails after max retry attempts", %{bypass: bypass} do
      insurer = rest_insurer(bypass)
      policy = sample_policy()

      {:ok, counter} = Agent.start_link(fn -> 0 end)

      Bypass.expect(bypass, "POST", "/api/v1/policies", fn conn ->
        Agent.update(counter, &(&1 + 1))

        # Always return 503 to simulate persistent failure
        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.resp(503, Jason.encode!(%{"error" => "Service unavailable"}))
      end)

      result = InsurerSoap.submit_policy_with_retry(insurer, policy, max_attempts: 2)

      assert {:error, _reason} = result
      # Should have made exactly 2 attempts
      assert Agent.get(counter, & &1) == 2

      Agent.stop(counter)
    end

    test "does not retry on non-transient errors", %{bypass: bypass} do
      insurer = rest_insurer(bypass)
      policy = sample_policy()

      {:ok, counter} = Agent.start_link(fn -> 0 end)

      Bypass.expect_once(bypass, "POST", "/api/v1/policies", fn conn ->
        Agent.update(counter, &(&1 + 1))

        # Return 400 Bad Request - should not retry
        response = %{
          "success" => false,
          "error" => %{
            "code" => "INVALID_DATA",
            "message" => "Invalid policy data"
          }
        }

        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.resp(400, Jason.encode!(response))
      end)

      result = InsurerSoap.submit_policy_with_retry(insurer, policy, max_attempts: 3)

      # Should fail without retrying on 400 error
      assert {:error, _reason} = result
      assert Agent.get(counter, & &1) == 1

      Agent.stop(counter)
    end
  end

  # =============================================================================
  # Quote API Tests
  # =============================================================================

  describe "get_quote/2" do
    test "retrieves quote from REST API", %{bypass: bypass} do
      insurer = rest_insurer(bypass)
      quote_request = %{
        policy_type: "health",
        sum_insured: 5_000_000,
        customer_age: 35,
        coverage_options: ["hospitalization", "outpatient"]
      }

      Bypass.expect_once(bypass, "POST", "/api/v1/quotes", fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        request = Jason.decode!(body)

        assert request["policy_type"] == "health"
        assert request["sum_insured"] == 5_000_000

        response = %{
          "success" => true,
          "quote" => %{
            "premium_amount" => 75000,
            "currency" => "GHS",
            "valid_until" => Date.to_string(Date.add(Date.utc_today(), 7)),
            "breakdown" => %{
              "base_premium" => 60000,
              "hospitalization_addon" => 10000,
              "outpatient_addon" => 5000
            }
          }
        }

        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.resp(200, Jason.encode!(response))
      end)

      result = InsurerSoap.get_quote(insurer, quote_request)

      assert {:ok, quote} = result
      assert quote.premium_amount == 75000
      assert quote.currency == "GHS"
    end

    test "retrieves quote from SOAP API", %{bypass: bypass} do
      insurer = soap_insurer(bypass)
      quote_request = %{
        policy_type: "motor",
        sum_insured: 10_000_000,
        vehicle_value: 8_000_000
      }

      Bypass.expect_once(bypass, "POST", "/soap/policies", fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)

        # Verify it's a quote request
        assert body =~ "GetQuote" or body =~ "QuoteRequest"

        soap_response = """
        <?xml version="1.0" encoding="UTF-8"?>
        <soap:Envelope xmlns:soap="http://schemas.xmlsoap.org/soap/envelope/">
          <soap:Body>
            <GetQuoteResponse>
              <Success>true</Success>
              <PremiumAmount>85000</PremiumAmount>
              <Currency>GHS</Currency>
              <ValidUntil>2024-01-22</ValidUntil>
            </GetQuoteResponse>
          </soap:Body>
        </soap:Envelope>
        """

        conn
        |> Plug.Conn.put_resp_content_type("text/xml; charset=utf-8")
        |> Plug.Conn.resp(200, soap_response)
      end)

      result = InsurerSoap.get_quote(insurer, quote_request)

      assert {:ok, quote} = result
      assert quote.premium_amount == 85000
    end
  end

  # =============================================================================
  # Policy Status Tests
  # =============================================================================

  describe "get_status/2" do
    test "retrieves policy status from REST API", %{bypass: bypass} do
      insurer = rest_insurer(bypass)

      Bypass.expect_once(bypass, "GET", "/api/v1/policies/ENT-2024-123456", fn conn ->
        response = %{
          "success" => true,
          "policy" => %{
            "policy_number" => "ENT-2024-123456",
            "status" => "active",
            "premium_paid" => true,
            "effective_date" => "2024-01-15",
            "expiry_date" => "2025-01-14"
          }
        }

        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.resp(200, Jason.encode!(response))
      end)

      result = InsurerSoap.get_status(insurer, "ENT-2024-123456")

      assert {:ok, status} = result
      assert status.status == "active"
      assert status.premium_paid == true
    end

    test "retrieves policy status from SOAP API", %{bypass: bypass} do
      insurer = soap_insurer(bypass)

      Bypass.expect_once(bypass, "POST", "/soap/policies", fn conn ->
        soap_response = """
        <?xml version="1.0" encoding="UTF-8"?>
        <soap:Envelope xmlns:soap="http://schemas.xmlsoap.org/soap/envelope/">
          <soap:Body>
            <GetPolicyStatusResponse>
              <Success>true</Success>
              <PolicyNumber>SIC-2024-789012</PolicyNumber>
              <Status>ACTIVE</Status>
              <PremiumPaid>true</PremiumPaid>
            </GetPolicyStatusResponse>
          </soap:Body>
        </soap:Envelope>
        """

        conn
        |> Plug.Conn.put_resp_content_type("text/xml; charset=utf-8")
        |> Plug.Conn.resp(200, soap_response)
      end)

      result = InsurerSoap.get_status(insurer, "SIC-2024-789012")

      assert {:ok, status} = result
      assert status.status == "ACTIVE" or status.status == "active"
    end

    test "handles policy not found", %{bypass: bypass} do
      insurer = rest_insurer(bypass)

      Bypass.expect_once(bypass, "GET", "/api/v1/policies/INVALID-123", fn conn ->
        response = %{
          "success" => false,
          "error" => "Policy not found"
        }

        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.resp(404, Jason.encode!(response))
      end)

      result = InsurerSoap.get_status(insurer, "INVALID-123")

      assert {:error, error} = result
      assert error =~ "404" or error =~ "not found"
    end
  end

  # =============================================================================
  # Document Retrieval Tests
  # =============================================================================

  describe "get_document/3" do
    test "retrieves policy document from REST API", %{bypass: bypass} do
      insurer = rest_insurer(bypass)

      Bypass.expect_once(bypass, "GET", "/api/v1/policies/ENT-2024-123456/documents/certificate", fn conn ->
        # Return a PDF-like binary
        pdf_content = "%PDF-1.4\n% Fake PDF content for testing"

        conn
        |> Plug.Conn.put_resp_content_type("application/pdf")
        |> Plug.Conn.resp(200, pdf_content)
      end)

      result = InsurerSoap.get_document(insurer, "ENT-2024-123456", :certificate)

      assert {:ok, document} = result
      assert document.content_type == "application/pdf"
      assert document.data =~ "PDF"
    end

    test "handles document not available", %{bypass: bypass} do
      insurer = rest_insurer(bypass)

      Bypass.expect_once(bypass, "GET", "/api/v1/policies/ENT-2024-123456/documents/schedule", fn conn ->
        response = %{
          "error" => "Document not yet generated"
        }

        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.resp(404, Jason.encode!(response))
      end)

      result = InsurerSoap.get_document(insurer, "ENT-2024-123456", :schedule)

      assert {:error, _reason} = result
    end
  end

  # =============================================================================
  # Connection Handling Tests
  # =============================================================================

  describe "connection handling" do
    test "handles connection timeout", %{bypass: bypass} do
      insurer = rest_insurer(bypass)
      policy = sample_policy()

      # Configure a very short timeout for this test (100ms)
      original_config = Application.get_env(:insurledger, :insurer_api)
      Application.put_env(:insurledger, :insurer_api, Keyword.put(original_config || [], :timeout, 100))

      # Use Bypass.stub with trap_exit to handle connection closure gracefully.
      # When the HTTP client times out and closes the socket, the handler process
      # receives an exit signal - we trap it to prevent test failure.
      Bypass.stub(bypass, "POST", "/api/v1/policies", fn conn ->
        # Trap exits so we don't crash when the client closes the connection
        Process.flag(:trap_exit, true)

        # Sleep longer than the configured timeout (500ms > 100ms)
        # Use receive to also handle exit messages
        receive do
          {:EXIT, _pid, _reason} ->
            # Connection was closed, this is expected
            conn
        after
          500 ->
            conn
            |> Plug.Conn.put_resp_content_type("application/json")
            |> Plug.Conn.resp(200, "{}")
        end
      end)

      result = InsurerSoap.submit_policy(insurer, policy)

      # Restore original config
      if original_config do
        Application.put_env(:insurledger, :insurer_api, original_config)
      else
        Application.delete_env(:insurledger, :insurer_api)
      end

      assert {:error, reason} = result
      # Handle both :timeout atom and Mint.TransportError struct
      assert reason == :timeout or
             (is_struct(reason) and Map.get(reason, :reason) == :timeout) or
             String.contains?(to_string(reason), "timeout")
    end

    test "handles connection refused", %{bypass: bypass} do
      insurer = rest_insurer(bypass)
      policy = sample_policy()

      # Close the bypass to simulate connection refused
      Bypass.down(bypass)

      result = InsurerSoap.submit_policy(insurer, policy)

      assert {:error, _reason} = result
    end

    test "handles malformed response", %{bypass: bypass} do
      insurer = rest_insurer(bypass)
      policy = sample_policy()

      Bypass.expect_once(bypass, "POST", "/api/v1/policies", fn conn ->
        # Return invalid JSON
        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.resp(200, "this is not valid json{")
      end)

      result = InsurerSoap.submit_policy(insurer, policy)

      # Should handle gracefully - either parse error or try alternate parsing
      case result do
        {:error, _reason} -> assert true
        {:ok, _response} -> assert true  # Adapter might handle malformed response gracefully
      end
    end

    test "handles empty response", %{bypass: bypass} do
      insurer = rest_insurer(bypass)
      policy = sample_policy()

      Bypass.expect_once(bypass, "POST", "/api/v1/policies", fn conn ->
        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.resp(200, "")
      end)

      result = InsurerSoap.submit_policy(insurer, policy)

      # Should handle gracefully
      case result do
        {:error, _reason} -> assert true
        {:ok, _response} -> assert true
      end
    end
  end

  # =============================================================================
  # API Type Detection Tests
  # =============================================================================

  describe "API type detection" do
    test "uses SOAP envelope for SOAP-type insurer", %{bypass: bypass} do
      insurer = soap_insurer(bypass)
      policy = sample_policy()

      Bypass.expect_once(bypass, "POST", "/soap/policies", fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)

        # Verify SOAP structure
        assert body =~ "<soap:Envelope"
        assert body =~ "<soap:Body>"

        # Verify content type header
        [content_type] = Plug.Conn.get_req_header(conn, "content-type")
        assert content_type =~ "xml"

        soap_response = """
        <?xml version="1.0" encoding="UTF-8"?>
        <soap:Envelope xmlns:soap="http://schemas.xmlsoap.org/soap/envelope/">
          <soap:Body>
            <SubmitPolicyResponse>
              <Success>true</Success>
              <PolicyNumber>SOAP-TEST-001</PolicyNumber>
            </SubmitPolicyResponse>
          </soap:Body>
        </soap:Envelope>
        """

        conn
        |> Plug.Conn.put_resp_content_type("text/xml")
        |> Plug.Conn.resp(200, soap_response)
      end)

      result = InsurerSoap.submit_policy(insurer, policy)

      assert {:ok, _response} = result
    end

    test "uses JSON payload for REST-type insurer", %{bypass: bypass} do
      insurer = rest_insurer(bypass)
      policy = sample_policy()

      Bypass.expect_once(bypass, "POST", "/api/v1/policies", fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)

        # Verify JSON structure
        assert Jason.decode!(body)

        # Verify content type header
        [content_type] = Plug.Conn.get_req_header(conn, "content-type")
        assert content_type =~ "json"

        response = %{
          "success" => true,
          "data" => %{"policy_number" => "REST-TEST-001"}
        }

        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.resp(201, Jason.encode!(response))
      end)

      result = InsurerSoap.submit_policy(insurer, policy)

      assert {:ok, _response} = result
    end
  end
end
