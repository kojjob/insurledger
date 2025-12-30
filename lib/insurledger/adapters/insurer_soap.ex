defmodule InsurLedger.Adapters.InsurerSoap do
  @moduledoc """
  Adapter for submitting insurance policies to West African insurers via SOAP/REST APIs.

  This adapter supports multiple insurers with different API configurations:
  - SIC Insurance (Ghana) - SOAP API
  - Enterprise Insurance (Ghana) - SOAP API
  - NSIA Insurance (Nigeria) - REST API
  - Leadway Assurance (Nigeria) - SOAP API

  ## Supported Operations
  - Policy submission to insurer systems
  - Premium quote retrieval
  - Policy status checking
  - Policy document retrieval

  ## Policy Submission Flow
  1. Agent creates policy in InsurLedger
  2. Customer pays premium via Paystack
  3. PolicySubmissionWorker triggers submission
  4. This adapter formats and sends to insurer
  5. Insurer returns policy number and confirmation
  6. Policy status updated to :active

  ## Configuration
  Insurer-specific configuration is stored in the insurers table:
  - api_endpoint: Base URL for the insurer's API
  - api_type: "SOAP", "REST", or "GraphQL"
  - api_credentials: Encrypted credentials map
  - sandbox_mode: Whether to use sandbox/test environment

  ## Environment Variables (fallback)
  - INSURER_DEFAULT_TIMEOUT - Request timeout in ms (default: 30000)
  - INSURER_RETRY_ATTEMPTS - Number of retries (default: 3)
  """

  require Logger

  # No aliases needed - we work with maps/structs generically

  # Default configuration
  @default_timeout 30_000
  @default_retries 3
  @retry_delays [1_000, 3_000, 5_000]

  # SOAP envelope templates
  @soap_envelope_header """
  <?xml version="1.0" encoding="UTF-8"?>
  <soap:Envelope xmlns:soap="http://schemas.xmlsoap.org/soap/envelope/"
                 xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"
                 xmlns:xsd="http://www.w3.org/2001/XMLSchema">
    <soap:Body>
  """

  @soap_envelope_footer """
    </soap:Body>
  </soap:Envelope>
  """

  # ============================================================================
  # Policy Submission
  # ============================================================================

  @doc """
  Submits a policy to the insurer's system.

  This is the primary function called after a policy payment is confirmed.
  It formats the policy data according to the insurer's requirements and
  sends it to their API.

  ## Parameters
  - `insurer` - The Insurer struct with API configuration
  - `policy` - The Policy struct to submit

  ## Returns
  - `{:ok, result}` - Submission successful with insurer policy number
  - `{:error, reason}` - Submission failed

  ## Result Map
  ```
  %{
    success: true,
    insurer_policy_id: "INS-2024-001234",
    policy_number: "SIC-MOT-2024-001234",
    confirmation_code: "CONF123ABC",
    effective_date: ~D[2024-01-15],
    expiry_date: ~D[2025-01-14],
    insurer_response: %{...},  # Raw response for audit
    submitted_at: ~U[2024-01-15 10:30:00Z]
  }
  ```

  ## Example
      {:ok, result} = InsurerSoap.submit_policy(insurer, policy)
      # => {:ok, %{insurer_policy_id: "SIC-MOT-2024-001234", ...}}
  """
  def submit_policy(%{} = insurer, %{} = policy) do
    Logger.info("InsurerSoap: Submitting policy #{Map.get(policy, :id)} to #{Map.get(insurer, :code)}")

    with {:ok, :api_ready} <- check_api_ready(insurer),
         {:ok, request} <- build_submit_request(insurer, policy),
         {:ok, response} <- send_request(insurer, request, :submit_policy) do
      result = normalize_submit_response(response, insurer)
      Logger.info("InsurerSoap: Policy submitted successfully - #{result.policy_number}")
      {:ok, result}
    else
      {:error, :insurer_not_active} ->
        Logger.error("InsurerSoap: Insurer #{insurer.code} is not active")
        {:error, :insurer_not_active}

      {:error, :no_api_endpoint} ->
        Logger.error("InsurerSoap: Insurer #{insurer.code} has no API endpoint configured")
        {:error, :no_api_endpoint}

      {:error, :no_api_credentials} ->
        Logger.error("InsurerSoap: Insurer #{insurer.code} has no API credentials")
        {:error, :no_api_credentials}

      {:error, reason} ->
        Logger.error("InsurerSoap: Failed to submit policy - #{inspect(reason)}")
        {:error, reason}
    end
  end

  @doc """
  Submits a policy with automatic retry on transient failures.

  Use this for background job processing where retries are acceptable.

  ## Parameters
  - `insurer` - The Insurer struct
  - `policy` - The Policy struct
  - `opts` - Options:
    - `:max_retries` - Maximum retry attempts (default: 3)
    - `:retry_delays` - List of delays in ms (default: [1000, 3000, 5000])

  ## Returns
  Same as `submit_policy/2`
  """
  def submit_policy_with_retry(%{} = insurer, %{} = policy, opts \\ []) do
    # Support both :max_attempts (total attempts including first) and :max_retries (retries after first)
    max_retries =
      case Keyword.get(opts, :max_attempts) do
        nil -> Keyword.get(opts, :max_retries, get_max_retries())
        attempts when is_integer(attempts) and attempts > 0 -> attempts - 1
        _ -> get_max_retries()
      end
    retry_delays = Keyword.get(opts, :retry_delays, get_retry_delays())

    do_submit_with_retry(insurer, policy, 0, max_retries, retry_delays)
  end

  defp do_submit_with_retry(insurer, policy, attempt, max_retries, retry_delays) do
    case submit_policy(insurer, policy) do
      {:ok, result} ->
        {:ok, result}

      {:error, reason} ->
        if attempt < max_retries and is_transient_error?(reason) do
          delay = get_retry_delay(retry_delays, attempt)
          Logger.warning("InsurerSoap: Retry #{attempt + 1}/#{max_retries} after #{delay}ms - #{inspect(reason)}")
          if delay > 0, do: Process.sleep(delay)
          do_submit_with_retry(insurer, policy, attempt + 1, max_retries, retry_delays)
        else
          {:error, reason}
        end
    end
  end

  defp get_retry_delay([], _attempt), do: 0
  defp get_retry_delay(delays, attempt) do
    Enum.at(delays, attempt) || List.last(delays) || 0
  end

  defp is_transient_error?(:timeout), do: true
  defp is_transient_error?(:connection_refused), do: true
  defp is_transient_error?(:connection_closed), do: true
  defp is_transient_error?({:http_error, status}) when status in [502, 503, 504], do: true
  defp is_transient_error?(_), do: false

  # ============================================================================
  # Premium Quote
  # ============================================================================

  @doc """
  Retrieves a premium quote from the insurer.

  Use this to get real-time premium calculations from the insurer
  before a policy is created.

  ## Parameters
  - `insurer` - The Insurer struct
  - `quote_params` - Map containing:
    - `:policy_type` (required) - "motor", "health", "life", etc.
    - `:sum_insured` (required) - Amount to insure in smallest unit
    - `:currency` (required) - "GHS" or "NGN"
    - `:customer_info` (optional) - Map with customer details
    - `:risk_data` (optional) - Type-specific risk information

  ## Returns
  - `{:ok, quote}` - Quote retrieved successfully
  - `{:error, reason}` - Quote retrieval failed

  ## Quote Result
  ```
  %{
    quote_reference: "QT-2024-001234",
    premium_amount: 150000,  # in pesewas/kobo
    currency: "GHS",
    sum_insured: 5000000,
    cover_period_months: 12,
    breakdown: %{
      base_premium: 120000,
      levy: 18000,
      stamp_duty: 12000
    },
    valid_until: ~U[2024-01-16 10:30:00Z],
    terms_and_conditions: "..."
  }
  ```

  ## Example
      {:ok, quote} = InsurerSoap.get_quote(insurer, %{
        policy_type: "motor",
        sum_insured: 5_000_000,
        currency: "GHS",
        risk_data: %{
          vehicle_make: "Toyota",
          vehicle_model: "Corolla",
          vehicle_year: 2020
        }
      })
  """
  def get_quote(%{} = insurer, quote_params) when is_map(quote_params) do
    Logger.info("InsurerSoap: Getting quote from #{Map.get(insurer, :code)} for #{Map.get(quote_params, :policy_type)}")

    with {:ok, :api_ready} <- check_api_ready(insurer),
         {:ok, request} <- build_quote_request(insurer, quote_params),
         {:ok, response} <- send_request(insurer, request, :get_quote) do
      quote = normalize_quote_response(response, insurer)
      Logger.info("InsurerSoap: Quote received - #{quote.quote_reference}")
      {:ok, quote}
    else
      {:error, reason} ->
        Logger.error("InsurerSoap: Failed to get quote - #{inspect(reason)}")
        {:error, reason}
    end
  end

  # ============================================================================
  # Policy Status
  # ============================================================================

  @doc """
  Checks the status of a policy with the insurer.

  Use this to verify policy status or retrieve updated information
  from the insurer's system.

  ## Parameters
  - `insurer` - The Insurer struct
  - `policy_reference` - Either the InsurLedger policy ID or insurer's policy number

  ## Returns
  - `{:ok, status}` - Status retrieved successfully
  - `{:error, reason}` - Status retrieval failed

  ## Status Result
  ```
  %{
    insurer_policy_id: "SIC-MOT-2024-001234",
    status: :active,
    effective_date: ~D[2024-01-15],
    expiry_date: ~D[2025-01-14],
    premium_paid: true,
    claims_count: 0,
    last_updated: ~U[2024-01-15 10:30:00Z]
  }
  ```

  ## Example
      {:ok, status} = InsurerSoap.get_status(insurer, "SIC-MOT-2024-001234")
  """
  def get_status(%{} = insurer, policy_reference) when is_binary(policy_reference) do
    Logger.info("InsurerSoap: Checking status for #{policy_reference} with #{Map.get(insurer, :code)}")

    with {:ok, :api_ready} <- check_api_ready(insurer),
         {:ok, request} <- build_status_request(insurer, policy_reference),
         {:ok, response} <- send_request(insurer, request, :get_status) do
      status = normalize_status_response(response, insurer)
      Logger.info("InsurerSoap: Status retrieved - #{status.status}")
      {:ok, status}
    else
      {:error, reason} ->
        Logger.error("InsurerSoap: Failed to get status - #{inspect(reason)}")
        {:error, reason}
    end
  end

  # ============================================================================
  # Policy Document Retrieval
  # ============================================================================

  @doc """
  Retrieves a policy document (certificate, schedule) from the insurer.

  ## Parameters
  - `insurer` - The Insurer struct
  - `policy_reference` - The insurer's policy number
  - `document_type` - :certificate, :schedule, :receipt, or :full

  ## Returns
  - `{:ok, document}` - Document retrieved
  - `{:error, reason}` - Retrieval failed

  ## Document Result
  ```
  %{
    document_type: :certificate,
    format: :pdf,
    content: <<binary PDF data>>,
    filename: "SIC-MOT-2024-001234-Certificate.pdf"
  }
  ```
  """
  def get_document(%{} = insurer, policy_reference, document_type \\ :certificate) do
    Logger.info("InsurerSoap: Getting #{document_type} for #{policy_reference}")

    with {:ok, :api_ready} <- check_api_ready(insurer),
         {:ok, request} <- build_document_request(insurer, policy_reference, document_type),
         {:ok, response} <- send_request(insurer, request, :get_document) do
      document = normalize_document_response(response, document_type)
      {:ok, document}
    else
      {:error, reason} ->
        Logger.error("InsurerSoap: Failed to get document - #{inspect(reason)}")
        {:error, reason}
    end
  end

  # ============================================================================
  # Request Building
  # ============================================================================

  # Helper to normalize api_type to uppercase for case-insensitive matching
  defp get_api_type(insurer) do
    api_type = Map.get(insurer, :api_type)
    if is_binary(api_type), do: String.upcase(api_type), else: api_type
  end

  defp build_submit_request(insurer, policy) do
    case get_api_type(insurer) do
      "SOAP" -> build_soap_submit_request(insurer, policy)
      "REST" -> build_rest_submit_request(insurer, policy)
      api_type -> {:error, {:unsupported_api_type, api_type}}
    end
  end

  defp build_soap_submit_request(insurer, policy) do
    # Build SOAP XML request
    soap_action = get_soap_action(insurer, :submit_policy)
    body = build_soap_submit_body(insurer, policy)

    {:ok, %{
      type: :soap,
      action: soap_action,
      body: wrap_soap_envelope(body),
      content_type: "text/xml; charset=utf-8"
    }}
  end

  defp build_rest_submit_request(insurer, policy) do
    # Build REST JSON request
    body = build_rest_submit_body(insurer, policy)

    {:ok, %{
      type: :rest,
      method: :post,
      path: "/policies",
      body: body,
      content_type: "application/json"
    }}
  end

  defp build_quote_request(insurer, params) do
    case get_api_type(insurer) do
      "SOAP" ->
        soap_action = get_soap_action(insurer, :get_quote)
        body = build_soap_quote_body(insurer, params)

        {:ok, %{
          type: :soap,
          action: soap_action,
          body: wrap_soap_envelope(body),
          content_type: "text/xml; charset=utf-8"
        }}

      "REST" ->
        body = build_rest_quote_body(insurer, params)

        {:ok, %{
          type: :rest,
          method: :post,
          path: "/quotes",
          body: body,
          content_type: "application/json"
        }}

      api_type ->
        {:error, {:unsupported_api_type, api_type}}
    end
  end

  defp build_status_request(insurer, policy_reference) do
    case get_api_type(insurer) do
      "SOAP" ->
        soap_action = get_soap_action(insurer, :get_status)
        body = build_soap_status_body(insurer, policy_reference)

        {:ok, %{
          type: :soap,
          action: soap_action,
          body: wrap_soap_envelope(body),
          content_type: "text/xml; charset=utf-8"
        }}

      "REST" ->
        {:ok, %{
          type: :rest,
          method: :get,
          path: "/policies/#{policy_reference}",
          body: nil,
          content_type: "application/json"
        }}

      api_type ->
        {:error, {:unsupported_api_type, api_type}}
    end
  end

  defp build_document_request(insurer, policy_ref, doc_type) do
    case get_api_type(insurer) do
      "SOAP" ->
        soap_action = get_soap_action(insurer, :get_document)
        body = build_soap_document_body(insurer, policy_ref, doc_type)

        {:ok, %{
          type: :soap,
          action: soap_action,
          body: wrap_soap_envelope(body),
          content_type: "text/xml; charset=utf-8"
        }}

      "REST" ->
        {:ok, %{
          type: :rest,
          method: :get,
          path: "/policies/#{policy_ref}/documents/#{doc_type}",
          body: nil,
          content_type: "application/json"
        }}

      api_type ->
        {:error, {:unsupported_api_type, api_type}}
    end
  end

  # ============================================================================
  # SOAP Body Builders
  # ============================================================================

  defp build_soap_submit_body(insurer, policy) do
    credentials = get_credentials(insurer)

    """
      <SubmitPolicy xmlns="#{get_namespace(insurer)}">
        <Authentication>
          <Username>#{credentials[:username]}</Username>
          <Password>#{credentials[:password]}</Password>
          <AgentCode>#{credentials[:agent_code]}</AgentCode>
        </Authentication>
        <Policy>
          <ReferenceNumber>#{get_policy_id(policy)}</ReferenceNumber>
          <PolicyType>#{format_policy_type(get_policy_type(policy))}</PolicyType>
          <Customer>
            <FullName>#{escape_xml(get_customer_name(policy))}</FullName>
            <PhoneNumber>#{get_customer_phone(policy)}</PhoneNumber>
            <Email>#{get_customer_email(policy) || ""}</Email>
            <IDType>#{get_customer_id_type(policy) || ""}</IDType>
            <IDNumber>#{get_customer_id_number(policy) || ""}</IDNumber>
          </Customer>
          <Cover>
            <SumInsured>#{get_sum_insured(policy)}</SumInsured>
            <Premium>#{get_premium_amount(policy)}</Premium>
            <Currency>#{get_currency(policy)}</Currency>
            <StartDate>#{format_date(get_cover_start_date(policy))}</StartDate>
            <EndDate>#{format_date(get_cover_end_date(policy))}</EndDate>
          </Cover>
          #{build_policy_data_xml(policy)}
        </Policy>
      </SubmitPolicy>
    """
  end

  defp build_soap_quote_body(insurer, params) do
    credentials = get_credentials(insurer)

    """
      <GetQuote xmlns="#{get_namespace(insurer)}">
        <Authentication>
          <Username>#{credentials[:username]}</Username>
          <Password>#{credentials[:password]}</Password>
        </Authentication>
        <QuoteRequest>
          <PolicyType>#{format_policy_type(params[:policy_type])}</PolicyType>
          <SumInsured>#{params[:sum_insured]}</SumInsured>
          <Currency>#{params[:currency]}</Currency>
          #{build_risk_data_xml(params[:risk_data])}
        </QuoteRequest>
      </GetQuote>
    """
  end

  defp build_soap_status_body(insurer, policy_reference) do
    credentials = get_credentials(insurer)

    """
      <GetPolicyStatus xmlns="#{get_namespace(insurer)}">
        <Authentication>
          <Username>#{credentials[:username]}</Username>
          <Password>#{credentials[:password]}</Password>
        </Authentication>
        <PolicyReference>#{policy_reference}</PolicyReference>
      </GetPolicyStatus>
    """
  end

  defp build_soap_document_body(insurer, policy_reference, document_type) do
    credentials = get_credentials(insurer)

    """
      <GetPolicyDocument xmlns="#{get_namespace(insurer)}">
        <Authentication>
          <Username>#{credentials[:username]}</Username>
          <Password>#{credentials[:password]}</Password>
        </Authentication>
        <PolicyReference>#{policy_reference}</PolicyReference>
        <DocumentType>#{format_document_type(document_type)}</DocumentType>
      </GetPolicyDocument>
    """
  end

  # ============================================================================
  # REST Body Builders
  # ============================================================================

  defp build_rest_submit_body(insurer, policy) do
    credentials = get_credentials(insurer)

    %{
      reference_number: get_policy_id(policy),
      policy_type: to_string(get_policy_type(policy)),
      customer: %{
        full_name: get_customer_name(policy),
        phone_number: get_customer_phone(policy),
        email: get_customer_email(policy),
        id_type: get_customer_id_type(policy),
        id_number: get_customer_id_number(policy)
      },
      cover: %{
        sum_insured: get_sum_insured(policy),
        premium: get_premium_amount(policy),
        currency: get_currency(policy),
        start_date: Date.to_iso8601(get_cover_start_date(policy)),
        end_date: Date.to_iso8601(get_cover_end_date(policy))
      },
      policy_data: get_policy_data(policy) || %{},
      auth: %{
        api_key: credentials[:api_key],
        agent_code: credentials[:agent_code]
      }
    }
  end

  defp build_rest_quote_body(_insurer, params) do
    %{
      policy_type: to_string(params[:policy_type]),
      sum_insured: params[:sum_insured],
      currency: params[:currency],
      risk_data: params[:risk_data] || %{}
    }
  end

  # ============================================================================
  # Policy Data XML Builders (Type-specific)
  # ============================================================================

  defp build_policy_data_xml(policy) do
    policy_type = get_policy_type(policy)
    data = get_policy_data(policy)

    case {policy_type, is_map(data)} do
      {:motor, true} ->
        """
              <MotorDetails>
                <VehicleMake>#{escape_xml(data["vehicle_make"] || "")}</VehicleMake>
                <VehicleModel>#{escape_xml(data["vehicle_model"] || "")}</VehicleModel>
                <VehicleYear>#{data["vehicle_year"] || ""}</VehicleYear>
                <VehicleRegistration>#{data["vehicle_registration"] || ""}</VehicleRegistration>
                <ChassisNumber>#{data["chassis_number"] || ""}</ChassisNumber>
                <EngineNumber>#{data["engine_number"] || ""}</EngineNumber>
                <VehicleColor>#{data["vehicle_color"] || ""}</VehicleColor>
                <VehicleUsage>#{data["vehicle_usage"] || "private"}</VehicleUsage>
                <CoverType>#{data["cover_type"] || "comprehensive"}</CoverType>
              </MotorDetails>
        """

      {:health, true} ->
        """
              <HealthDetails>
                <DateOfBirth>#{data["date_of_birth"] || ""}</DateOfBirth>
                <Gender>#{data["gender"] || ""}</Gender>
                <PlanType>#{data["plan_type"] || "basic"}</PlanType>
                <PreExistingConditions>#{data["pre_existing_conditions"] || "none"}</PreExistingConditions>
                <DependentsCount>#{data["dependents_count"] || 0}</DependentsCount>
              </HealthDetails>
        """

      {:life, true} ->
        """
              <LifeDetails>
                <DateOfBirth>#{data["date_of_birth"] || ""}</DateOfBirth>
                <Occupation>#{escape_xml(data["occupation"] || "")}</Occupation>
                <BeneficiaryName>#{escape_xml(data["beneficiary_name"] || "")}</BeneficiaryName>
                <BeneficiaryRelationship>#{data["beneficiary_relationship"] || ""}</BeneficiaryRelationship>
                <BeneficiaryPhone>#{data["beneficiary_phone"] || ""}</BeneficiaryPhone>
              </LifeDetails>
        """

      {:property, true} ->
        """
              <PropertyDetails>
                <PropertyAddress>#{escape_xml(data["property_address"] || "")}</PropertyAddress>
                <PropertyType>#{data["property_type"] || "residential"}</PropertyType>
                <ConstructionType>#{data["construction_type"] || ""}</ConstructionType>
                <YearBuilt>#{data["year_built"] || ""}</YearBuilt>
              </PropertyDetails>
        """

      {:travel, true} ->
        """
              <TravelDetails>
                <Destination>#{escape_xml(data["destination"] || "")}</Destination>
                <TravelStartDate>#{data["travel_start_date"] || ""}</TravelStartDate>
                <TravelEndDate>#{data["travel_end_date"] || ""}</TravelEndDate>
                <TravelPurpose>#{data["travel_purpose"] || "leisure"}</TravelPurpose>
                <TravelersCount>#{data["travelers_count"] || 1}</TravelersCount>
              </TravelDetails>
        """

      _ ->
        ""
    end
  end

  # Helper to normalize policy_type to atom for case-insensitive matching
  # Uses Map.get because Ecto structs don't implement Access behaviour
  defp get_policy_type(policy) do
    policy_type = Map.get(policy, :policy_type)
    if is_atom(policy_type), do: policy_type, else: String.to_existing_atom(to_string(policy_type))
  rescue
    _ -> nil
  end

  # Helper to get policy_data from map or struct
  # Uses Map.get which works on both maps and Ecto structs (structs don't implement Access behaviour)
  defp get_policy_data(policy) do
    Map.get(policy, :policy_data) || %{}
  end

  # Helper functions to access policy fields from maps or structs
  # Using Map.get instead of bracket access because Ecto structs don't implement Access behaviour
  defp get_policy_id(policy), do: Map.get(policy, :id)
  defp get_customer_name(policy), do: Map.get(policy, :customer_name)
  defp get_customer_phone(policy), do: Map.get(policy, :customer_phone)
  defp get_customer_email(policy), do: Map.get(policy, :customer_email)
  defp get_customer_id_type(policy), do: Map.get(policy, :customer_id_type)
  defp get_customer_id_number(policy), do: Map.get(policy, :customer_id_number)
  defp get_sum_insured(policy), do: Map.get(policy, :sum_insured)
  defp get_premium_amount(policy), do: Map.get(policy, :premium_amount)
  defp get_currency(policy), do: Map.get(policy, :currency)
  defp get_cover_start_date(policy), do: Map.get(policy, :cover_start_date)
  defp get_cover_end_date(policy), do: Map.get(policy, :cover_end_date)

  defp build_risk_data_xml(nil), do: ""
  defp build_risk_data_xml(data) when is_map(data) do
    xml_elements = Enum.map(data, fn {key, value} ->
      tag_name = key |> to_string() |> Macro.camelize()
      "<#{tag_name}>#{escape_xml(to_string(value))}</#{tag_name}>"
    end)

    "<RiskData>#{Enum.join(xml_elements, "\n")}</RiskData>"
  end

  # ============================================================================
  # Response Normalization
  # ============================================================================

  defp normalize_submit_response(response, insurer) do
    case {get_api_type(insurer), is_map(response)} do
      {"SOAP", _} ->
        # Parse SOAP response - check for success/failure
        success_value = extract_soap_value(response, "Success")
        # Default to true if Success element not present (legacy behavior)
        # but false if explicitly set to "false"
        is_success = success_value != "false"

        policy_number = extract_soap_value(response, "PolicyNumber")
        insurer_policy_id = extract_soap_value(response, "InsurerPolicyID") || policy_number
        confirmation_code = extract_soap_value(response, "ConfirmationCode")
        effective_date = extract_soap_date(response, "EffectiveDate")
        expiry_date = extract_soap_date(response, "ExpiryDate")

        # Extract error details if not successful
        error_code = if(!is_success, do: extract_soap_value(response, "ErrorCode"))
        error_message = if(!is_success, do: extract_soap_value(response, "ErrorMessage"))

        %{
          success: is_success,
          insurer_policy_id: insurer_policy_id,
          policy_number: policy_number,
          confirmation_code: confirmation_code,
          effective_date: effective_date,
          expiry_date: expiry_date,
          error_code: error_code,
          error_message: error_message,
          insurer_response: response,
          submitted_at: DateTime.utc_now()
        }

      {"REST", true} ->
        # REST responses may wrap data in a "data" key
        data = response["data"] || response

        # Explicitly check for success == true to avoid treating missing keys as success
        # A valid success response must have success: true AND a policy_number
        policy_number = data["policy_number"] || response["policy_number"]
        is_success = response["success"] == true && is_binary(policy_number)

        %{
          success: is_success,
          insurer_policy_id: data["insurer_policy_id"] || data["policy_id"] || response["policy_id"],
          policy_number: policy_number,
          confirmation_code: data["confirmation_code"] || response["confirmation_code"],
          effective_date: parse_date(data["effective_date"] || response["effective_date"]),
          expiry_date: parse_date(data["expiry_date"] || response["expiry_date"]),
          insurer_response: response,
          submitted_at: DateTime.utc_now()
        }

      # Fallback for empty or invalid responses (e.g., empty string from HTTP errors)
      _ ->
        %{
          success: false,
          insurer_policy_id: nil,
          policy_number: nil,
          confirmation_code: nil,
          effective_date: nil,
          expiry_date: nil,
          insurer_response: %{"error_message" => "Invalid or empty response from insurer", "raw_response" => inspect(response)},
          submitted_at: DateTime.utc_now()
        }
    end
  end

  defp normalize_quote_response(response, insurer) do
    case get_api_type(insurer) do
      "SOAP" ->
        %{
          quote_reference: extract_soap_value(response, "QuoteReference"),
          premium_amount: extract_soap_integer(response, "PremiumAmount"),
          currency: extract_soap_value(response, "Currency"),
          sum_insured: extract_soap_integer(response, "SumInsured"),
          cover_period_months: extract_soap_integer(response, "CoverPeriodMonths") || 12,
          breakdown: %{
            base_premium: extract_soap_integer(response, "BasePremium"),
            levy: extract_soap_integer(response, "Levy"),
            stamp_duty: extract_soap_integer(response, "StampDuty")
          },
          valid_until: DateTime.utc_now() |> DateTime.add(24 * 60 * 60, :second),
          terms_and_conditions: extract_soap_value(response, "TermsAndConditions")
        }

      "REST" when is_map(response) ->
        # Unwrap nested quote object if present (API response envelope pattern)
        quote_data = response["quote"] || response

        %{
          quote_reference: quote_data["quote_reference"],
          premium_amount: quote_data["premium_amount"],
          currency: quote_data["currency"],
          sum_insured: quote_data["sum_insured"],
          cover_period_months: quote_data["cover_period_months"] || 12,
          breakdown: quote_data["breakdown"] || %{},
          valid_until: parse_datetime(quote_data["valid_until"]) ||
                       DateTime.utc_now() |> DateTime.add(24 * 60 * 60, :second),
          terms_and_conditions: quote_data["terms_and_conditions"]
        }

      _ ->
        %{
          quote_reference: nil,
          premium_amount: nil,
          currency: nil,
          sum_insured: nil,
          cover_period_months: 12,
          breakdown: %{},
          valid_until: DateTime.utc_now() |> DateTime.add(24 * 60 * 60, :second),
          terms_and_conditions: nil
        }
    end
  end

  defp normalize_status_response(response, insurer) do
    case get_api_type(insurer) do
      "SOAP" ->
        status_string = extract_soap_value(response, "Status") || "unknown"

        %{
          insurer_policy_id: extract_soap_value(response, "PolicyNumber"),
          status: normalize_status_string(status_string),
          effective_date: extract_soap_date(response, "EffectiveDate"),
          expiry_date: extract_soap_date(response, "ExpiryDate"),
          premium_paid: extract_soap_value(response, "PremiumPaid") == "true",
          claims_count: extract_soap_integer(response, "ClaimsCount") || 0,
          last_updated: DateTime.utc_now()
        }

      "REST" when is_map(response) ->
        # REST responses may wrap data in a "policy" key
        policy_data = response["policy"] || response

        %{
          insurer_policy_id: policy_data["policy_number"],
          status: normalize_status_string(policy_data["status"]),
          effective_date: parse_date(policy_data["effective_date"]),
          expiry_date: parse_date(policy_data["expiry_date"]),
          premium_paid: policy_data["premium_paid"] == true,
          claims_count: policy_data["claims_count"] || 0,
          last_updated: DateTime.utc_now()
        }

      _ ->
        %{
          insurer_policy_id: nil,
          status: "unknown",
          effective_date: nil,
          expiry_date: nil,
          premium_paid: false,
          claims_count: 0,
          last_updated: DateTime.utc_now()
        }
    end
  end

  defp normalize_document_response(response, document_type) do
    # Handle both SOAP (base64 encoded) and REST (binary) responses
    content = case response do
      %{"DocumentContent" => base64} -> Base.decode64!(base64)
      %{"document_content" => base64} when is_binary(base64) -> Base.decode64!(base64)
      binary when is_binary(binary) -> binary
      _ -> nil
    end

    filename = case response do
      %{"Filename" => name} -> name
      %{"filename" => name} -> name
      _ -> "policy-#{document_type}.pdf"
    end

    %{
      document_type: document_type,
      content_type: "application/pdf",
      data: content,
      filename: filename
    }
  end

  defp normalize_status_string(status) when is_binary(status) do
    case String.downcase(status) do
      "active" -> "active"
      "inforce" -> "active"
      "in_force" -> "active"
      "pending" -> "submitted"
      "submitted" -> "submitted"
      "cancelled" -> "cancelled"
      "canceled" -> "cancelled"
      "expired" -> "expired"
      "lapsed" -> "expired"
      "rejected" -> "rejected"
      "draft" -> "draft"
      _ -> "unknown"
    end
  end

  defp normalize_status_string(_), do: "unknown"

  # ============================================================================
  # HTTP Communication
  # ============================================================================

  defp send_request(insurer, request, operation) do
    url = build_url(insurer, request)
    headers = build_headers(insurer, request)
    timeout = get_timeout()

    Logger.debug("InsurerSoap: #{operation} - #{request.type} request to #{url}")

    result = case request.type do
      :soap ->
        Req.post(url,
          headers: headers ++ [{"SOAPAction", request.action}],
          body: request.body,
          receive_timeout: timeout
        )

      :rest when request.method == :post ->
        Req.post(url,
          headers: headers,
          json: request.body,
          receive_timeout: timeout
        )

      :rest when request.method == :get ->
        Req.get(url,
          headers: headers,
          receive_timeout: timeout
        )
    end

    case result do
      {:ok, %Req.Response{status: status, body: body}} when status in 200..299 ->
        {:ok, parse_response_body(body, request.type)}

      {:ok, %Req.Response{status: status, body: body}} when status in [502, 503, 504] ->
        # Return transient HTTP errors as tuples for retry logic recognition
        Logger.warning("InsurerSoap: Transient HTTP #{status} - #{inspect(body)}")
        {:error, {:http_error, status}}

      {:ok, %Req.Response{status: status, body: body}} ->
        Logger.error("InsurerSoap: HTTP #{status} - #{inspect(body)}")
        # Convert HTTP errors to descriptive strings, extracting SOAP fault details if present
        {:error, format_http_error(status, body, request.type)}

      {:error, %Req.TransportError{reason: :timeout}} ->
        {:error, :timeout}

      {:error, %Req.TransportError{reason: reason}} ->
        {:error, reason}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp parse_response_body(body, :soap) when is_binary(body) do
    # Return raw XML for parsing
    body
  end

  defp parse_response_body(body, :rest) when is_map(body), do: body
  defp parse_response_body(body, :rest) when is_binary(body) do
    case Jason.decode(body) do
      {:ok, parsed} -> parsed
      {:error, _} -> body
    end
  end

  # Format HTTP errors as descriptive strings
  # For SOAP faults, extract the fault string and details
  defp format_http_error(status, body, :soap) when is_binary(body) do
    # Try to extract SOAP fault information
    fault_string = extract_soap_fault_string(body)
    error_code = extract_soap_value(body, "ErrorCode")
    error_message = extract_soap_value(body, "ErrorMessage")

    cond do
      fault_string && error_code ->
        "SOAP fault: #{fault_string} [#{error_code}] #{error_message}"

      fault_string ->
        "SOAP fault: #{fault_string}"

      error_code && error_message ->
        "SOAP error [#{error_code}]: #{error_message}"

      true ->
        "HTTP #{status} error: #{String.slice(body, 0, 200)}"
    end
  end

  defp format_http_error(status, body, :rest) when is_binary(body) do
    case Jason.decode(body) do
      {:ok, decoded} -> format_rest_error_map(status, decoded)
      _ -> "HTTP #{status} error: #{String.slice(body, 0, 200)}"
    end
  end

  defp format_http_error(status, body, :rest) when is_map(body) do
    format_rest_error_map(status, body)
  end

  defp format_http_error(status, body, _type) do
    "HTTP #{status} error: #{inspect(body)}"
  end

  # Handle various REST error response formats
  defp format_rest_error_map(_status, %{"error" => %{"code" => code, "message" => message}}) do
    "#{code}: #{message}"
  end

  defp format_rest_error_map(_status, %{"error" => %{"message" => message}}) do
    message
  end

  defp format_rest_error_map(_status, %{"error" => error}) when is_binary(error) do
    error
  end

  defp format_rest_error_map(_status, %{"message" => message}) when is_binary(message) do
    message
  end

  defp format_rest_error_map(status, _body) do
    "HTTP #{status} error"
  end

  # Extract faultstring from SOAP fault envelope
  defp extract_soap_fault_string(body) when is_binary(body) do
    case Regex.run(~r/<(?:soap:)?faultstring>([^<]+)<\/(?:soap:)?faultstring>/i, body) do
      [_, value] -> String.trim(value)
      _ -> nil
    end
  end

  defp build_url(insurer, %{type: :rest, path: path}) do
    endpoint = get_api_endpoint(insurer)
    String.trim_trailing(endpoint || "", "/") <> path
  end

  defp build_url(insurer, _request) do
    get_api_endpoint(insurer)
  end

  defp get_api_endpoint(insurer) do
    Map.get(insurer, :api_endpoint)
  end

  defp build_headers(insurer, request) do
    base_headers = [
      {"Content-Type", request.content_type},
      {"Accept", request.content_type}
    ]

    case request.type do
      :rest ->
        credentials = get_credentials(insurer)
        api_key = credentials[:api_key]
        if api_key do
          base_headers ++ [{"Authorization", "Bearer #{api_key}"}]
        else
          base_headers
        end

      :soap ->
        base_headers
    end
  end

  # ============================================================================
  # Helper Functions
  # ============================================================================

  defp check_api_ready(insurer) do
    # Use Map.get to handle both struct and map access (Ecto structs don't implement Access)
    status = Map.get(insurer, :status)
    endpoint = get_api_endpoint(insurer)
    credentials = Map.get(insurer, :api_credentials)

    cond do
      status != :active ->
        {:error, :insurer_not_active}

      is_nil(endpoint) or endpoint == "" ->
        {:error, :no_api_endpoint}

      is_nil(credentials) or credentials == %{} ->
        {:error, :no_api_credentials}

      true ->
        {:ok, :api_ready}
    end
  end

  defp get_credentials(insurer) do
    creds = Map.get(insurer, :api_credentials)

    if is_map(creds) do
      %{
        username: creds["username"],
        password: creds["password"],
        api_key: creds["api_key"],
        agent_code: creds["agent_code"],
        partner_id: creds["partner_id"]
      }
    else
      %{}
    end
  end

  defp get_namespace(insurer) do
    code = get_insurer_code(insurer)

    case code do
      "SIC" -> "http://sicinsurance.com.gh/api/v1"
      "ENTERPRISE" -> "http://enterpriseinsurance.com.gh/ws"
      "NSIA" -> "http://nsia.com.ng/api/v2"
      "LEADWAY" -> "http://leadway.com/insurance/api"
      _ -> get_api_endpoint(insurer)
    end
  end

  defp get_insurer_code(insurer) do
    Map.get(insurer, :code)
  end

  defp get_soap_action(insurer, operation) do
    code = get_insurer_code(insurer)

    base = case code do
      "SIC" -> "http://sicinsurance.com.gh/api/v1"
      "ENTERPRISE" -> "http://enterpriseinsurance.com.gh/ws"
      "NSIA" -> "http://nsia.com.ng/api/v2"
      "LEADWAY" -> "http://leadway.com/insurance/api"
      _ -> "http://insurledger.com/api"
    end

    action = case operation do
      :submit_policy -> "SubmitPolicy"
      :get_quote -> "GetQuote"
      :get_status -> "GetPolicyStatus"
      :get_document -> "GetPolicyDocument"
    end

    "#{base}/#{action}"
  end

  defp wrap_soap_envelope(body) do
    @soap_envelope_header <> body <> @soap_envelope_footer
  end

  defp format_policy_type(type) when is_atom(type) do
    type
    |> to_string()
    |> String.upcase()
  end

  defp format_policy_type(type), do: String.upcase(to_string(type))

  defp format_document_type(:certificate), do: "CERTIFICATE"
  defp format_document_type(:schedule), do: "SCHEDULE"
  defp format_document_type(:receipt), do: "RECEIPT"
  defp format_document_type(:full), do: "FULL"
  defp format_document_type(type), do: String.upcase(to_string(type))

  defp format_date(nil), do: ""
  defp format_date(%Date{} = date), do: Date.to_iso8601(date)
  defp format_date(date) when is_binary(date), do: date

  defp parse_date(nil), do: nil
  defp parse_date(%Date{} = date), do: date
  defp parse_date(date_string) when is_binary(date_string) do
    case Date.from_iso8601(date_string) do
      {:ok, date} -> date
      {:error, _} -> nil
    end
  end

  defp parse_datetime(nil), do: nil
  defp parse_datetime(%DateTime{} = dt), do: dt
  defp parse_datetime(dt_string) when is_binary(dt_string) do
    case DateTime.from_iso8601(dt_string) do
      {:ok, dt, _} -> dt
      {:error, _} -> nil
    end
  end

  defp escape_xml(nil), do: ""
  defp escape_xml(text) when is_binary(text) do
    text
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
    |> String.replace("\"", "&quot;")
    |> String.replace("'", "&apos;")
  end

  defp escape_xml(value), do: escape_xml(to_string(value))

  # Simple XML value extraction (for production, use a proper XML parser like SweetXml)
  defp extract_soap_value(xml, tag) when is_binary(xml) do
    regex = ~r/<#{tag}[^>]*>([^<]*)<\/#{tag}>/i
    case Regex.run(regex, xml) do
      [_, value] -> String.trim(value)
      _ -> nil
    end
  end

  defp extract_soap_value(_, _), do: nil

  defp extract_soap_integer(xml, tag) do
    case extract_soap_value(xml, tag) do
      nil -> nil
      value -> String.to_integer(value)
    end
  rescue
    _ -> nil
  end

  defp extract_soap_date(xml, tag) do
    case extract_soap_value(xml, tag) do
      nil -> nil
      value -> parse_date(value)
    end
  end

  defp get_timeout do
    Application.get_env(:insurledger, :insurer_api)[:timeout] ||
      String.to_integer(System.get_env("INSURER_DEFAULT_TIMEOUT") || "#{@default_timeout}")
  end

  defp get_max_retries do
    case Application.get_env(:insurledger, :insurer_api)[:max_retries] do
      nil -> @default_retries
      value when is_integer(value) -> value
      _ -> @default_retries
    end
  end

  defp get_retry_delays do
    case Application.get_env(:insurledger, :insurer_api)[:retry_delays] do
      nil -> @retry_delays
      [] -> []
      delays when is_list(delays) -> delays
      _ -> @retry_delays
    end
  end
end
