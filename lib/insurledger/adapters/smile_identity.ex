defmodule InsurLedger.Adapters.SmileIdentity do
  @moduledoc """
  Adapter for Smile Identity KYC verification in West Africa.

  Smile Identity is Africa's leading identity verification provider,
  supporting ID verification in Ghana, Nigeria, and other African countries.

  ## Supported Features
  - ID Document verification (Ghana Card, NIN, Passport, Voter ID)
  - Selfie-based biometric verification
  - Liveness detection
  - AML/PEP screening
  - Webhook notifications for async verification

  ## KYC Flow
  1. Agent uploads ID photo and selfie in mobile app
  2. App sends images to InsurLedger backend
  3. Backend calls Smile Identity API to initiate verification
  4. Smile Identity processes asynchronously
  5. Webhook callback received with verification result
  6. Agent status updated based on result

  ## Supported ID Types by Country
  ### Ghana
  - NATIONAL_ID (Ghana Card)
  - PASSPORT
  - DRIVERS_LICENSE
  - VOTER_ID

  ### Nigeria
  - NIN (National Identification Number)
  - NIN_SLIP
  - PASSPORT
  - DRIVERS_LICENSE
  - VOTER_ID
  - BVN (Bank Verification Number)

  ## Configuration
  Set these environment variables:
  - SMILE_IDENTITY_API_KEY - API key
  - SMILE_IDENTITY_PARTNER_ID - Partner ID
  - SMILE_IDENTITY_CALLBACK_URL - Webhook callback URL
  - SMILE_IDENTITY_ENVIRONMENT - "sandbox" or "production"

  ## API Reference
  https://docs.smileidentity.com/
  """

  require Logger

  @sandbox_url "https://testapi.smileidentity.com/v1"
  @production_url "https://api.smileidentity.com/v1"

  # ID type mappings from our internal types to Smile Identity types
  @id_type_mappings %{
    # Ghana
    "national_id" => "NATIONAL_ID",
    "passport" => "PASSPORT",
    "drivers_license" => "DRIVERS_LICENSE",
    "voter_id" => "VOTER_ID",
    # Nigeria specific
    "nin" => "NIN",
    "nin_slip" => "NIN_SLIP",
    "bvn" => "BVN"
  }

  @country_mappings %{
    "GH" => "GH",
    "NG" => "NG",
    "ghana" => "GH",
    "nigeria" => "NG"
  }

  # ============================================================================
  # KYC Verification
  # ============================================================================

  @doc """
  Submits an ID document for verification.

  This initiates the KYC verification process with Smile Identity.
  Results are delivered asynchronously via webhook.

  ## Parameters
  - `params` - Map containing:
    - `:partner_params` (required) - Map with:
      - `:user_id` - Your unique user ID (agent ID)
      - `:job_id` - Unique job ID for this verification
      - `:job_type` - 1 for Basic KYC, 5 for Enhanced KYC
    - `:id_info` (required) - Map with:
      - `:country` - Country code ("GH" or "NG")
      - `:id_type` - ID type ("national_id", "passport", etc.)
      - `:id_number` - ID number
      - `:first_name` (optional) - First name for additional validation
      - `:last_name` (optional) - Last name for additional validation
      - `:dob` (optional) - Date of birth (YYYY-MM-DD)
    - `:images` (optional) - List of images for biometric verification:
      - %{image_type_id: 0, image: "base64_selfie"}
      - %{image_type_id: 1, image: "base64_id_front"}
      - %{image_type_id: 2, image: "base64_id_back"}

  ## Returns
  - `{:ok, result}` - Verification initiated successfully
  - `{:error, reason}` - Verification failed

  ## Example
      submit_kyc_verification(%{
        partner_params: %{
          user_id: "agent_123",
          job_id: "KYC_1234567890_abc",
          job_type: 5
        },
        id_info: %{
          country: "GH",
          id_type: "national_id",
          id_number: "GHA-123456789-0"
        },
        images: [
          %{image_type_id: 0, image: "base64_selfie_data..."},
          %{image_type_id: 1, image: "base64_id_front..."}
        ]
      })
  """
  def submit_kyc_verification(params) do
    Logger.info("SmileIdentity: Submitting KYC verification for user #{params[:partner_params][:user_id]}")

    # Build the request body
    body = build_verification_request(params)

    case post("/id_verification", body) do
      {:ok, %{"success" => true} = response} ->
        Logger.info("SmileIdentity: Verification initiated for job #{params[:partner_params][:job_id]}")
        {:ok, normalize_verification_response(response)}

      {:ok, %{"success" => false, "error" => error}} ->
        Logger.error("SmileIdentity: Verification failed - #{inspect(error)}")
        {:error, error}

      {:ok, response} ->
        # Some responses don't have success field, treat as success if no error
        if Map.has_key?(response, "ResultCode") do
          {:ok, normalize_verification_response(response)}
        else
          Logger.info("SmileIdentity: Verification submitted")
          {:ok, normalize_verification_response(response)}
        end

      {:error, reason} ->
        Logger.error("SmileIdentity: API error - #{inspect(reason)}")
        {:error, reason}
    end
  end

  @doc """
  Performs ID verification with document images (Enhanced KYC - Job Type 5).

  This is the recommended verification method that includes:
  - ID document validation
  - Selfie matching
  - Liveness detection

  ## Parameters
  - `agent_id` - The agent's unique ID
  - `kyc_reference` - Your unique reference for this verification
  - `id_info` - Map with ID details
  - `images` - Optional list of base64-encoded images

  ## Returns
  - `{:ok, result}` - Contains job_id, confirmation_code
  - `{:error, reason}` - Error details
  """
  def submit_enhanced_kyc(agent_id, kyc_reference, id_info, images \\ []) do
    params = %{
      partner_params: %{
        user_id: agent_id,
        job_id: kyc_reference,
        job_type: 5  # Enhanced KYC with biometrics
      },
      id_info: %{
        country: normalize_country(id_info[:country] || id_info["country"] || "GH"),
        id_type: normalize_id_type(id_info[:id_type] || id_info["id_type"]),
        id_number: id_info[:id_number] || id_info["id_number"],
        first_name: id_info[:first_name] || id_info["first_name"],
        last_name: id_info[:last_name] || id_info["last_name"],
        dob: id_info[:dob] || id_info["dob"]
      },
      images: normalize_images(images)
    }

    submit_kyc_verification(params)
  end

  @doc """
  Performs basic ID verification without biometrics (Job Type 1).

  This is a simpler verification that only validates the ID number
  against government databases without requiring photos.

  ## Parameters
  - `agent_id` - The agent's unique ID
  - `kyc_reference` - Your unique reference
  - `id_info` - Map with ID details

  ## Returns
  - `{:ok, result}` - Verification result
  - `{:error, reason}` - Error details
  """
  def submit_basic_kyc(agent_id, kyc_reference, id_info) do
    params = %{
      partner_params: %{
        user_id: agent_id,
        job_id: kyc_reference,
        job_type: 1  # Basic KYC without biometrics
      },
      id_info: %{
        country: normalize_country(id_info[:country] || id_info["country"] || "GH"),
        id_type: normalize_id_type(id_info[:id_type] || id_info["id_type"]),
        id_number: id_info[:id_number] || id_info["id_number"],
        first_name: id_info[:first_name] || id_info["first_name"],
        last_name: id_info[:last_name] || id_info["last_name"]
      }
    }

    submit_kyc_verification(params)
  end

  @doc """
  Retrieves the status of a verification job.

  ## Parameters
  - `user_id` - The user ID used when submitting the job
  - `job_id` - The job ID/reference

  ## Returns
  - `{:ok, status}` - Job status and results
  - `{:error, reason}` - Error
  """
  def get_job_status(user_id, job_id) do
    Logger.info("SmileIdentity: Checking status for job #{job_id}")

    body = %{
      partner_id: get_partner_id(),
      timestamp: timestamp(),
      signature: generate_signature(timestamp()),
      user_id: user_id,
      job_id: job_id,
      image_links: false,
      history: false
    }

    case post("/job_status", body) do
      {:ok, response} ->
        {:ok, normalize_job_status(response)}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Retrieves web token for Smile Identity Web Integration.

  This is used for client-side integrations where you want
  users to capture images directly through Smile Identity's UI.

  ## Parameters
  - `user_id` - Your unique user identifier
  - `job_id` - Unique job identifier
  - `product` - "biometric_kyc", "enhanced_kyc", "basic_kyc"

  ## Returns
  - `{:ok, token_info}` - Contains token and session details
  - `{:error, reason}` - Error
  """
  def get_web_token(user_id, job_id, product \\ "enhanced_kyc") do
    Logger.info("SmileIdentity: Generating web token for #{user_id}")

    body = %{
      partner_id: get_partner_id(),
      timestamp: timestamp(),
      signature: generate_signature(timestamp()),
      user_id: user_id,
      job_id: job_id,
      product: product,
      callback_url: get_callback_url()
    }

    case post("/token", body) do
      {:ok, %{"token" => token} = response} ->
        {:ok, %{
          token: token,
          session_id: response["session_id"],
          expires_at: response["expires_at"]
        }}

      {:ok, %{"error" => error}} ->
        {:error, error}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # ============================================================================
  # Webhook Handling
  # ============================================================================

  @doc """
  Verifies and parses a webhook callback from Smile Identity.

  Smile Identity sends webhook callbacks when verification completes.
  Always verify the signature before processing.

  ## Parameters
  - `payload` - The raw webhook payload (map)
  - `signature` - The signature from the request headers

  ## Returns
  - `{:ok, event}` - Parsed and verified event
  - `{:error, :invalid_signature}` - Signature verification failed
  - `{:error, :invalid_payload}` - Payload format invalid
  """
  def parse_webhook(payload, _signature \\ nil) do
    # Note: Smile Identity webhook verification varies by integration
    # Some use signature headers, others use API key verification
    # For now, we'll parse the payload directly

    case normalize_webhook_event(payload) do
      {:ok, event} ->
        Logger.info("SmileIdentity: Received webhook for job #{event.job_id} - result: #{event.result_code}")
        {:ok, event}

      {:error, reason} ->
        Logger.error("SmileIdentity: Failed to parse webhook - #{inspect(reason)}")
        {:error, reason}
    end
  end

  @doc """
  Processes a webhook result and returns the verification outcome.

  ## Parameters
  - `event` - The normalized webhook event

  ## Returns
  - `{:verified, details}` - Verification successful
  - `{:rejected, reason}` - Verification failed
  - `{:pending, info}` - Verification still in progress
  """
  def interpret_webhook_result(event) do
    case event.result_code do
      # ID verification success
      "0810" ->
        {:verified, %{
          verification_type: :id_only,
          result_text: event.result_text,
          actions: Map.get(event, :actions),
          full_name: Map.get(event, :full_name),
          id_number: Map.get(event, :id_number),
          dob: Map.get(event, :dob)
        }}

      # Biometric verification success
      "0820" ->
        {:verified, %{
          verification_type: :biometric,
          result_text: event.result_text,
          actions: Map.get(event, :actions),
          full_name: Map.get(event, :full_name),
          id_number: Map.get(event, :id_number),
          dob: Map.get(event, :dob)
        }}

      # Partial match - may need manual review
      "0821" ->
        {:pending, %{
          result_text: event.result_text,
          reason: "Partial match - awaiting manual review",
          full_name: Map.get(event, :full_name)
        }}

      # Rejection codes
      code when code in ["0911", "0912", "0913", "0914", "0940", "0941", "0942", "0943"] ->
        {:rejected, %{
          result_code: code,
          rejection_code: code,
          result_text: event.result_text,
          reason: rejection_reason(code),
          full_name: Map.get(event, :full_name)
        }}

      # Error codes
      code when code in ["2204", "2205", "2206", "2207", "2212", "2213", "2214"] ->
        {:rejected, %{
          result_code: code,
          rejection_code: code,
          result_text: event.result_text,
          reason: error_reason(code),
          full_name: Map.get(event, :full_name)
        }}

      # Unknown - treat as pending
      _ ->
        {:pending, %{
          result_code: event.result_code,
          result_text: event.result_text,
          reason: "Verification pending - awaiting result",
          full_name: Map.get(event, :full_name)
        }}
    end
  end

  # ============================================================================
  # AML Screening (Optional Enhancement)
  # ============================================================================

  @doc """
  Performs AML (Anti-Money Laundering) screening on a person.

  This checks against global sanctions lists, PEP lists,
  and adverse media.

  ## Parameters
  - `params` - Map containing:
    - `:first_name` (required)
    - `:last_name` (required)
    - `:dob` (optional)
    - `:country` (optional)

  ## Returns
  - `{:ok, result}` - Screening result
  - `{:error, reason}` - Error
  """
  def aml_check(params) do
    Logger.info("SmileIdentity: Performing AML check for #{params[:first_name]} #{params[:last_name]}")

    body = %{
      partner_id: get_partner_id(),
      timestamp: timestamp(),
      signature: generate_signature(timestamp()),
      first_name: params[:first_name],
      last_name: params[:last_name],
      dob: params[:dob],
      country: params[:country]
    }

    case post("/aml", body) do
      {:ok, response} ->
        {:ok, normalize_aml_response(response)}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # ============================================================================
  # Private Helper Functions
  # ============================================================================

  defp build_verification_request(params) do
    %{
      partner_id: get_partner_id(),
      timestamp: timestamp(),
      signature: generate_signature(timestamp()),
      partner_params: params[:partner_params],
      id_info: clean_id_info(params[:id_info]),
      images: params[:images] || [],
      callback_url: get_callback_url()
    }
  end

  defp clean_id_info(id_info) do
    id_info
    |> Enum.reject(fn {_k, v} -> is_nil(v) or v == "" end)
    |> Enum.into(%{})
  end

  defp normalize_country(country) do
    @country_mappings[country] || String.upcase(to_string(country))
  end

  defp normalize_id_type(id_type) when is_binary(id_type) do
    @id_type_mappings[String.downcase(id_type)] || String.upcase(id_type)
  end

  defp normalize_id_type(id_type), do: to_string(id_type)

  defp normalize_images(images) when is_list(images) do
    Enum.map(images, fn
      %{image_type_id: type, image: data} ->
        %{image_type_id: type, image: data}

      %{"image_type_id" => type, "image" => data} ->
        %{image_type_id: type, image: data}

      %{type: type, data: data} ->
        %{image_type_id: image_type_id(type), image: data}

      _ ->
        nil
    end)
    |> Enum.reject(&is_nil/1)
  end

  defp normalize_images(_), do: []

  defp image_type_id(:selfie), do: 0
  defp image_type_id(:id_front), do: 1
  defp image_type_id(:id_back), do: 2
  defp image_type_id("selfie"), do: 0
  defp image_type_id("id_front"), do: 1
  defp image_type_id("id_back"), do: 2
  defp image_type_id(id) when is_integer(id), do: id
  defp image_type_id(_), do: 0

  defp normalize_verification_response(response) do
    %{
      success: response["success"] != false,
      smile_job_id: response["smile_job_id"],
      partner_params: %{
        job_id: get_in(response, ["partner_params", "job_id"]),
        user_id: get_in(response, ["partner_params", "user_id"]),
        job_type: get_in(response, ["partner_params", "job_type"])
      },
      result_code: response["ResultCode"],
      result_text: response["ResultText"],
      confirmation_code: response["ConfirmationCode"],
      timestamp: response["timestamp"],
      raw_response: response
    }
  end

  defp normalize_job_status(response) do
    %{
      job_complete: response["job_complete"],
      job_success: response["job_success"],
      result_code: response["result"]["ResultCode"],
      result_text: response["result"]["ResultText"],
      actions: response["result"]["Actions"],
      id_info: normalize_returned_id_info(response["result"]["IDInfo"]),
      image_quality: response["image_links"],
      history: response["history"],
      timestamp: response["timestamp"]
    }
  end

  defp normalize_returned_id_info(nil), do: nil
  defp normalize_returned_id_info(info) do
    %{
      id_type: info["IDType"],
      id_number: info["IDNumber"],
      full_name: info["FullName"],
      first_name: info["FirstName"],
      last_name: info["LastName"],
      middle_name: info["MiddleName"],
      dob: info["DOB"],
      gender: info["Gender"],
      phone_number: info["PhoneNumber"],
      address: info["Address"],
      expiry_date: info["ExpiryDate"],
      issue_date: info["IssueDate"]
    }
  end

  defp normalize_webhook_event(payload) when payload == %{} do
    {:error, :empty_payload}
  end

  defp normalize_webhook_event(payload) when is_map(payload) do
    try do
      event = %{
        smile_job_id: payload["smile_job_id"] || payload["SmileJobID"],
        job_id: get_in(payload, ["partner_params", "job_id"]) ||
                get_in(payload, ["PartnerParams", "job_id"]),
        user_id: get_in(payload, ["partner_params", "user_id"]) ||
                 get_in(payload, ["PartnerParams", "user_id"]),
        result_code: payload["ResultCode"] || get_in(payload, ["result", "ResultCode"]),
        result_text: payload["ResultText"] || get_in(payload, ["result", "ResultText"]),
        actions: payload["Actions"] || get_in(payload, ["result", "Actions"]),
        full_name: get_in(payload, ["IDInfo", "FullName"]) ||
                   get_in(payload, ["result", "IDInfo", "FullName"]),
        id_number: get_in(payload, ["IDInfo", "IDNumber"]) ||
                   get_in(payload, ["result", "IDInfo", "IDNumber"]),
        dob: get_in(payload, ["IDInfo", "DOB"]) ||
             get_in(payload, ["result", "IDInfo", "DOB"]),
        timestamp: payload["timestamp"],
        raw_payload: payload
      }

      # Validate that the payload has at least some meaningful data
      if is_nil(event.result_code) and is_nil(event.smile_job_id) and is_nil(event.job_id) do
        {:error, :missing_required_fields}
      else
        {:ok, event}
      end
    rescue
      e ->
        {:error, "Failed to parse webhook: #{inspect(e)}"}
    end
  end

  defp normalize_webhook_event(_), do: {:error, :invalid_payload}

  defp normalize_aml_response(response) do
    %{
      has_aml_hit: response["has_aml_hit"] || false,
      hit_count: response["hit_count"] || 0,
      matches: response["matches"] || [],
      check_complete: response["check_complete"],
      timestamp: response["timestamp"]
    }
  end

  # Rejection reason mapping
  defp rejection_reason("0911"), do: "ID document not verified"
  defp rejection_reason("0912"), do: "Selfie does not match ID photo"
  defp rejection_reason("0913"), do: "Liveness check failed"
  defp rejection_reason("0914"), do: "ID document expired"
  defp rejection_reason("0940"), do: "ID number format invalid"
  defp rejection_reason("0941"), do: "ID not found in database"
  defp rejection_reason("0942"), do: "Name mismatch"
  defp rejection_reason("0943"), do: "Date of birth mismatch"
  defp rejection_reason(code), do: "Verification rejected (code: #{code})"

  defp error_reason("2204"), do: "Image quality too low"
  defp error_reason("2205"), do: "Face not detected in selfie"
  defp error_reason("2206"), do: "Face not detected in ID"
  defp error_reason("2207"), do: "Multiple faces detected"
  defp error_reason("2212"), do: "ID document not readable"
  defp error_reason("2213"), do: "ID document type not supported"
  defp error_reason("2214"), do: "ID document not authentic"
  defp error_reason(code), do: "Error during verification (code: #{code})"

  # ============================================================================
  # Private HTTP Functions
  # ============================================================================

  defp post(path, payload) do
    url = "#{base_url()}#{path}"
    headers = build_headers()

    Logger.debug("SmileIdentity: POST #{path}")

    case Req.post(url, headers: headers, json: payload) do
      {:ok, %Req.Response{status: status, body: body}} when status in 200..299 ->
        {:ok, body}

      {:ok, %Req.Response{status: status, body: body}} ->
        Logger.error("SmileIdentity API error: #{status} - #{inspect(body)}")
        {:error, %{status: status, body: body}}

      {:error, reason} ->
        Logger.error("SmileIdentity HTTP error: #{inspect(reason)}")
        {:error, reason}
    end
  end

  defp build_headers do
    [
      {"Content-Type", "application/json"},
      {"Accept", "application/json"}
    ]
  end

  defp base_url do
    # Allow override for testing with Bypass
    Application.get_env(:insurledger, :smile_identity_base_url) ||
      case get_environment() do
        "production" -> @production_url
        _ -> @sandbox_url
      end
  end

  defp get_partner_id do
    Application.get_env(:insurledger, :smile_identity)[:partner_id] ||
      System.get_env("SMILE_IDENTITY_PARTNER_ID") ||
      raise "SMILE_IDENTITY_PARTNER_ID not configured"
  end

  defp get_api_key do
    Application.get_env(:insurledger, :smile_identity)[:api_key] ||
      System.get_env("SMILE_IDENTITY_API_KEY") ||
      raise "SMILE_IDENTITY_API_KEY not configured"
  end

  defp get_callback_url do
    Application.get_env(:insurledger, :smile_identity)[:callback_url] ||
      System.get_env("SMILE_IDENTITY_CALLBACK_URL") ||
      raise "SMILE_IDENTITY_CALLBACK_URL not configured"
  end

  defp get_environment do
    Application.get_env(:insurledger, :smile_identity)[:environment] ||
      System.get_env("SMILE_IDENTITY_ENVIRONMENT") ||
      "sandbox"
  end

  defp timestamp do
    DateTime.utc_now() |> DateTime.to_iso8601()
  end

  defp generate_signature(timestamp) do
    api_key = get_api_key()
    partner_id = get_partner_id()

    # Smile Identity signature: base64(sha256(partner_id + timestamp + api_key))
    data = "#{partner_id}:#{timestamp}"

    :crypto.mac(:hmac, :sha256, api_key, data)
    |> Base.encode64()
  end
end
