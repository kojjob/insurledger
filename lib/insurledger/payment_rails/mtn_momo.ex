defmodule InsurLedger.PaymentRails.MtnMomo do
  @moduledoc """
  MTN Mobile Money (MoMo) API integration for Ghana.

  This module provides a complete integration with MTN's MoMo API for:
  - Collection (Request to Pay) - Receive payments from customers
  - Disbursement (Transfer) - Send payments to recipients
  - Account validation - Verify account holder status

  ## Architecture

  MTN MoMo uses an async pattern:
  1. Initiate transaction → Returns 202 Accepted with reference ID
  2. Poll status endpoint or wait for callback
  3. Process final status (SUCCESSFUL, FAILED, PENDING)

  ## Configuration

  Required environment variables:
  - `MTN_MOMO_API_KEY` - API key from MTN developer portal
  - `MTN_MOMO_API_USER` - API user (UUID format)
  - `MTN_MOMO_API_SECRET` - API user secret (Base64)
  - `MTN_MOMO_SUBSCRIPTION_KEY` - Product subscription key
  - `MTN_MOMO_ENVIRONMENT` - "sandbox" or "production"

  ## Example Usage

      # Get token for collection
      {:ok, token} = MtnMomo.create_access_token(:collection)

      # Request payment from customer
      {:ok, txn} = MtnMomo.request_to_pay(%{
        amount: 10000,  # 100 GHS in pesewas
        currency: "GHS",
        payer_phone: "+233241234567",
        external_id: "order_123"
      }, token)

      # Check status
      {:ok, status} = MtnMomo.get_request_to_pay_status(txn.reference_id, token)
  """

  require Logger

  alias InsurLedger.PaymentRails.MtnMomo.{Token, Transaction}

  # MTN Ghana network prefixes
  @mtn_prefixes ["24", "54", "55", "59"]

  # API URLs
  @sandbox_url "https://sandbox.momodeveloper.mtn.com"
  @production_url "https://momoapi.mtn.com"

  # ============================================================================
  # Configuration
  # ============================================================================

  @doc """
  Returns the MTN MoMo configuration from application environment.
  """
  def config do
    config = Application.get_env(:insurledger, __MODULE__, [])

    %{
      api_key: Keyword.get(config, :api_key),
      api_user: Keyword.get(config, :api_user),
      api_secret: Keyword.get(config, :api_secret),
      subscription_key: Keyword.get(config, :subscription_key),
      environment: parse_environment(Keyword.get(config, :environment, "sandbox"))
    }
  end

  defp parse_environment("production"), do: :production
  defp parse_environment("prod"), do: :production
  defp parse_environment(_), do: :sandbox

  @doc """
  Returns the base URL for the given environment.
  """
  def base_url(:production), do: @production_url
  def base_url(:sandbox), do: @sandbox_url
  def base_url(_), do: @sandbox_url

  # ============================================================================
  # Token Management
  # ============================================================================

  @doc """
  Creates an OAuth 2.0 access token for the specified product.

  ## Parameters
    - `product` - `:collection` or `:disbursement`

  ## Returns
    - `{:ok, %Token{}}` on success
    - `{:error, reason}` on failure
  """
  def create_access_token(product) when product in [:collection, :disbursement] do
    config = config()
    base = base_url(config.environment)
    product_path = if product == :collection, do: "collection", else: "disbursement"
    url = "#{base}/#{product_path}/token/"

    credentials = Base.encode64("#{config.api_user}:#{config.api_secret}")

    headers = [
      {"Authorization", "Basic #{credentials}"},
      {"Ocp-Apim-Subscription-Key", config.subscription_key},
      {"Content-Type", "application/json"}
    ]

    case http_client().post(url, "", headers) do
      {:ok, %{status: 200, body: body}} ->
        token = %Token{
          access_token: body["access_token"],
          token_type: body["token_type"] || "Bearer",
          expires_in: body["expires_in"] || 3600,
          expires_at: DateTime.add(DateTime.utc_now(), body["expires_in"] || 3600, :second),
          product: product
        }

        {:ok, token}

      {:ok, %{status: 401}} ->
        {:error, :unauthorized}

      {:ok, %{status: status, body: body}} ->
        Logger.error("MTN MoMo token error: status=#{status}, body=#{inspect(body)}")
        {:error, {:token_error, status}}

      {:error, reason} ->
        Logger.error("MTN MoMo token request failed: #{inspect(reason)}")
        {:error, reason}
    end
  end

  @doc """
  Checks if a token is still valid (not expired).

  Tokens are considered invalid 60 seconds before actual expiry
  to account for network latency.
  """
  def token_valid?(%Token{expires_at: expires_at}) do
    buffer_seconds = 60
    expires_with_buffer = DateTime.add(expires_at, -buffer_seconds, :second)
    DateTime.compare(DateTime.utc_now(), expires_with_buffer) == :lt
  end

  def token_valid?(_), do: false

  # ============================================================================
  # Collection API (Request to Pay)
  # ============================================================================

  @doc """
  Initiates a payment request from a customer's mobile money account.

  ## Parameters
    - `params` - Map containing:
      - `:amount` - Amount in pesewas (integer)
      - `:currency` - Currency code (default: "GHS")
      - `:payer_phone` - Payer's phone number
      - `:payer_message` - Message shown to payer (optional)
      - `:payee_note` - Internal note (optional)
      - `:external_id` - Your reference ID
    - `token` - Valid collection token

  ## Returns
    - `{:ok, %Transaction{}}` with reference_id for status polling
    - `{:error, reason}` on failure
  """
  def request_to_pay(params, %Token{product: :collection} = token) do
    with :ok <- validate_amount(params.amount),
         {:ok, formatted_phone} <- validate_and_format_phone(params.payer_phone) do
      do_request_to_pay(params, formatted_phone, token)
    end
  end

  defp do_request_to_pay(params, formatted_phone, token) do
    config = config()
    base = base_url(config.environment)
    url = "#{base}/collection/v1_0/requesttopay"
    reference_id = Ecto.UUID.generate()

    body =
      Jason.encode!(%{
        "amount" => format_amount(params.amount),
        "currency" => params[:currency] || "GHS",
        "externalId" => params.external_id,
        "payer" => %{
          "partyIdType" => "MSISDN",
          "partyId" => formatted_phone
        },
        "payerMessage" => params[:payer_message] || "",
        "payeeNote" => params[:payee_note] || ""
      })

    headers = build_request_headers(token, reference_id, config)

    case http_client().post(url, body, headers) do
      {:ok, %{status: 202}} ->
        transaction = %Transaction{
          reference_id: reference_id,
          external_id: params.external_id,
          type: :collection,
          status: :pending,
          amount: params.amount,
          currency: params[:currency] || "GHS",
          payer_phone: formatted_phone,
          created_at: DateTime.utc_now()
        }

        Logger.info("MTN MoMo request_to_pay initiated: ref=#{reference_id}")
        {:ok, transaction}

      {:ok, %{status: _status, body: body}} when is_map(body) ->
        code = body["code"] || "UNKNOWN_ERROR"
        message = body["message"] || "Request failed"
        Logger.error("MTN MoMo request_to_pay failed: #{code} - #{message}")
        {:error, {:api_error, code, message}}

      {:ok, %{status: status}} ->
        {:error, {:api_error, "HTTP_#{status}", "Request failed with status #{status}"}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Gets the status of a request-to-pay transaction.

  ## Parameters
    - `reference_id` - The UUID reference from the initial request
    - `token` - Valid collection token

  ## Returns
    - `{:ok, %Transaction{}}` with current status
    - `{:error, reason}` on failure
  """
  def get_request_to_pay_status(reference_id, %Token{product: :collection} = token) do
    config = config()
    base = base_url(config.environment)
    url = "#{base}/collection/v1_0/requesttopay/#{reference_id}"
    headers = build_status_headers(token, config)

    case http_client().get(url, headers) do
      {:ok, %{status: 200, body: body}} ->
        transaction = parse_transaction_response(body, :collection, reference_id)
        {:ok, transaction}

      {:ok, %{status: 404}} ->
        {:error, :not_found}

      {:ok, %{status: status, body: body}} ->
        code = body["code"] || "UNKNOWN_ERROR"
        {:error, {:api_error, code, status}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # ============================================================================
  # Disbursement API (Transfer)
  # ============================================================================

  @doc """
  Initiates a transfer to a recipient's mobile money account.

  ## Parameters
    - `params` - Map containing:
      - `:amount` - Amount in pesewas (integer)
      - `:currency` - Currency code (default: "GHS")
      - `:payee_phone` - Recipient's phone number
      - `:payer_message` - Message from payer (optional)
      - `:payee_note` - Message to payee (optional)
      - `:external_id` - Your reference ID
    - `token` - Valid disbursement token

  ## Returns
    - `{:ok, %Transaction{}}` with reference_id for status polling
    - `{:error, reason}` on failure
  """
  def transfer(params, %Token{product: :disbursement} = token) do
    with :ok <- validate_amount(params.amount),
         {:ok, formatted_phone} <- validate_and_format_phone(params.payee_phone) do
      do_transfer(params, formatted_phone, token)
    end
  end

  defp do_transfer(params, formatted_phone, token) do
    config = config()
    base = base_url(config.environment)
    url = "#{base}/disbursement/v1_0/transfer"
    reference_id = Ecto.UUID.generate()

    body =
      Jason.encode!(%{
        "amount" => format_amount(params.amount),
        "currency" => params[:currency] || "GHS",
        "externalId" => params.external_id,
        "payee" => %{
          "partyIdType" => "MSISDN",
          "partyId" => formatted_phone
        },
        "payerMessage" => params[:payer_message] || "",
        "payeeNote" => params[:payee_note] || ""
      })

    headers = build_request_headers(token, reference_id, config)

    case http_client().post(url, body, headers) do
      {:ok, %{status: 202}} ->
        transaction = %Transaction{
          reference_id: reference_id,
          external_id: params.external_id,
          type: :disbursement,
          status: :pending,
          amount: params.amount,
          currency: params[:currency] || "GHS",
          payee_phone: formatted_phone,
          created_at: DateTime.utc_now()
        }

        Logger.info("MTN MoMo transfer initiated: ref=#{reference_id}")
        {:ok, transaction}

      {:ok, %{status: _status, body: body}} when is_map(body) ->
        code = body["code"] || "UNKNOWN_ERROR"
        message = body["message"] || "Transfer failed"
        Logger.error("MTN MoMo transfer failed: #{code} - #{message}")
        {:error, {:api_error, code, message}}

      {:ok, %{status: status}} ->
        {:error, {:api_error, "HTTP_#{status}", "Transfer failed with status #{status}"}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Gets the status of a transfer transaction.

  ## Parameters
    - `reference_id` - The UUID reference from the initial request
    - `token` - Valid disbursement token

  ## Returns
    - `{:ok, %Transaction{}}` with current status
    - `{:error, reason}` on failure
  """
  def get_transfer_status(reference_id, %Token{product: :disbursement} = token) do
    config = config()
    base = base_url(config.environment)
    url = "#{base}/disbursement/v1_0/transfer/#{reference_id}"
    headers = build_status_headers(token, config)

    case http_client().get(url, headers) do
      {:ok, %{status: 200, body: body}} ->
        transaction = parse_transaction_response(body, :disbursement, reference_id)
        {:ok, transaction}

      {:ok, %{status: 404}} ->
        {:error, :not_found}

      {:ok, %{status: status, body: body}} ->
        code = body["code"] || "UNKNOWN_ERROR"
        {:error, {:api_error, code, status}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # ============================================================================
  # Account Validation
  # ============================================================================

  @doc """
  Validates if a phone number is registered with MTN Mobile Money.

  ## Parameters
    - `phone` - Phone number to validate
    - `token` - Valid token (collection or disbursement)

  ## Returns
    - `{:ok, :active}` if account is active
    - `{:ok, :inactive}` if account exists but inactive
    - `{:error, :not_found}` if account doesn't exist
  """
  def validate_account_holder(phone, %Token{} = token) do
    with {:ok, formatted_phone} <- validate_and_format_phone(phone) do
      do_validate_account_holder(formatted_phone, token)
    end
  end

  defp do_validate_account_holder(formatted_phone, token) do
    config = config()
    product = if token.product == :collection, do: "collection", else: "disbursement"
    base = base_url(config.environment)
    url = "#{base}/#{product}/v1_0/accountholder/msisdn/#{formatted_phone}/active"
    headers = build_status_headers(token, config)

    case http_client().get(url, headers) do
      {:ok, %{status: 200, body: %{"result" => true}}} ->
        {:ok, :active}

      {:ok, %{status: 200, body: %{"result" => false}}} ->
        {:ok, :inactive}

      {:ok, %{status: 404}} ->
        {:error, :not_found}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # ============================================================================
  # Account Balance
  # ============================================================================

  @doc """
  Gets the account balance for the configured API user.

  ## Parameters
    - `token` - Valid token

  ## Returns
    - `{:ok, %{available_balance: integer, currency: String.t()}}` on success
    - `{:error, reason}` on failure
  """
  def get_account_balance(%Token{} = token) do
    config = config()
    product = if token.product == :collection, do: "collection", else: "disbursement"
    base = base_url(config.environment)
    url = "#{base}/#{product}/v1_0/account/balance"
    headers = build_status_headers(token, config)

    case http_client().get(url, headers) do
      {:ok, %{status: 200, body: body}} ->
        balance = %{
          available_balance: parse_amount(body["availableBalance"]),
          currency: body["currency"]
        }

        {:ok, balance}

      {:ok, %{status: status, body: body}} ->
        code = body["code"] || "UNKNOWN_ERROR"
        {:error, {:api_error, code, status}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # ============================================================================
  # Callback Processing
  # ============================================================================

  @doc """
  Processes a callback/webhook from MTN MoMo.

  ## Parameters
    - `payload` - The callback payload (map)

  ## Returns
    - `{:ok, %Transaction{}}` with parsed transaction data
    - `{:error, :invalid_callback}` if payload is invalid
  """
  def process_callback(%{"referenceId" => reference_id, "status" => status} = payload) do
    transaction = %Transaction{
      reference_id: reference_id,
      external_id: payload["externalId"],
      status: normalize_status(status),
      financial_transaction_id: payload["financialTransactionId"],
      failure_reason: extract_failure_reason(payload["reason"]),
      completed_at: DateTime.utc_now()
    }

    {:ok, transaction}
  end

  def process_callback(_), do: {:error, :invalid_callback}

  # ============================================================================
  # Phone Number Formatting
  # ============================================================================

  @doc """
  Formats a phone number to the MTN API format (233XXXXXXXXX).

  ## Examples

      iex> MtnMomo.format_phone("+233241234567")
      "233241234567"

      iex> MtnMomo.format_phone("0241234567")
      "233241234567"
  """
  def format_phone(phone) when is_binary(phone) do
    phone
    |> String.replace(~r/[\s\-\(\)]+/, "")
    |> do_format_phone()
  end

  defp do_format_phone("+" <> rest), do: rest
  defp do_format_phone("00" <> rest), do: rest
  defp do_format_phone("0" <> rest), do: "233" <> rest
  defp do_format_phone(phone) when byte_size(phone) == 9, do: "233" <> phone
  defp do_format_phone(phone), do: phone

  @doc """
  Validates if a phone number is an MTN Ghana number.

  MTN Ghana prefixes: 24, 54, 55, 59
  """
  def valid_mtn_number?(phone) when is_binary(phone) do
    formatted = format_phone(phone)

    case formatted do
      "233" <> rest when byte_size(rest) == 9 ->
        prefix = String.slice(rest, 0, 2)
        prefix in @mtn_prefixes

      _ ->
        false
    end
  end

  # ============================================================================
  # Amount Formatting
  # ============================================================================

  @doc """
  Formats an amount (in pesewas) to a string for the API.
  """
  def format_amount(amount) when is_integer(amount) and amount > 0 do
    Integer.to_string(amount)
  end

  @doc """
  Parses an amount string from the API to an integer (pesewas).
  """
  def parse_amount(amount_string) when is_binary(amount_string) do
    case Integer.parse(amount_string) do
      {amount, _} -> amount
      :error -> 0
    end
  end

  def parse_amount(_), do: 0

  # ============================================================================
  # Private Helpers
  # ============================================================================

  defp http_client do
    Application.get_env(:insurledger, :http_client, InsurLedger.HttpClient)
  end

  defp validate_amount(amount) when is_integer(amount) and amount > 0, do: :ok
  defp validate_amount(_), do: {:error, :invalid_amount}

  defp validate_and_format_phone(phone) do
    formatted = format_phone(phone)

    if valid_mtn_number?(phone) do
      {:ok, formatted}
    else
      {:error, :invalid_phone_number}
    end
  end

  defp build_request_headers(token, reference_id, config) do
    [
      {"Authorization", "Bearer #{token.access_token}"},
      {"X-Reference-Id", reference_id},
      {"X-Target-Environment", to_string(config.environment)},
      {"Ocp-Apim-Subscription-Key", config.subscription_key},
      {"Content-Type", "application/json"}
    ]
  end

  defp build_status_headers(token, config) do
    [
      {"Authorization", "Bearer #{token.access_token}"},
      {"X-Target-Environment", to_string(config.environment)},
      {"Ocp-Apim-Subscription-Key", config.subscription_key}
    ]
  end

  defp parse_transaction_response(body, type, reference_id) do
    %Transaction{
      reference_id: reference_id,
      external_id: body["externalId"],
      type: type,
      status: normalize_status(body["status"]),
      amount: parse_amount(body["amount"]),
      currency: body["currency"],
      financial_transaction_id: body["financialTransactionId"],
      failure_reason: extract_failure_reason(body["reason"]),
      payer_phone: get_in(body, ["payer", "partyId"]),
      payee_phone: get_in(body, ["payee", "partyId"])
    }
  end

  defp normalize_status("SUCCESSFUL"), do: :successful
  defp normalize_status("FAILED"), do: :failed
  defp normalize_status("PENDING"), do: :pending
  defp normalize_status("EXPIRED"), do: :expired
  defp normalize_status("REJECTED"), do: :rejected
  defp normalize_status(_), do: :unknown

  defp extract_failure_reason(%{"code" => code}), do: code
  defp extract_failure_reason(reason) when is_binary(reason), do: reason
  defp extract_failure_reason(_), do: nil
end
