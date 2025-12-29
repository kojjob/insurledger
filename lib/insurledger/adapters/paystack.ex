defmodule InsurLedger.Adapters.Paystack do
  @moduledoc """
  Adapter for Paystack payment processing with split payment support.

  Paystack enables insurance premium collection with automatic commission
  splitting to agents, brokers, and the platform.

  ## Supported Features
  - Subaccount management (for agents and brokers)
  - Transaction initialization with split configuration
  - Transaction verification
  - Webhook signature verification
  - Multi-currency support (GHS, NGN)

  ## Split Payment Flow
  1. Create subaccounts for agent and broker during onboarding
  2. When policy payment is initiated, configure split:
     - Agent subaccount receives agent commission
     - Broker subaccount receives broker commission
     - Main account receives platform fee + insurer amount
  3. Customer pays via card, mobile money, or bank transfer
  4. Paystack automatically distributes funds to subaccounts
  5. Webhook confirms success, triggering commission recording

  ## Configuration
  Set these environment variables:
  - PAYSTACK_SECRET_KEY - API secret key
  - PAYSTACK_PUBLIC_KEY - API public key (for frontend)
  - PAYSTACK_WEBHOOK_SECRET - Webhook signature verification secret

  ## API Reference
  https://paystack.com/docs/api
  """

  require Logger

  @base_url "https://api.paystack.co"

  # ============================================================================
  # Subaccount Management
  # ============================================================================

  @doc """
  Creates a subaccount for an agent or broker to receive commissions.

  ## Parameters
  - `params` - Map containing:
    - `:business_name` (required) - Name of the agent/broker
    - `:settlement_bank` (required) - Bank code (e.g., "044" for Access Bank)
    - `:account_number` (required) - Bank account number
    - `:percentage_charge` (optional) - Percentage of transaction to receive
    - `:description` (optional) - Description of the subaccount
    - `:primary_contact_email` (optional) - Contact email
    - `:primary_contact_phone` (optional) - Contact phone
    - `:metadata` (optional) - Additional metadata

  ## Returns
  - `{:ok, subaccount}` - Created subaccount with `subaccount_code`
  - `{:error, reason}` - Error with reason

  ## Example
      create_subaccount(%{
        business_name: "John Doe Insurance Agent",
        settlement_bank: "044",
        account_number: "0123456789",
        percentage_charge: 15.0
      })
  """
  def create_subaccount(params) do
    Logger.info("Paystack: Creating subaccount for #{params[:business_name]}")

    body = %{
      business_name: params[:business_name],
      settlement_bank: params[:settlement_bank],
      account_number: params[:account_number],
      percentage_charge: params[:percentage_charge],
      description: params[:description],
      primary_contact_email: params[:primary_contact_email],
      primary_contact_phone: params[:primary_contact_phone],
      metadata: params[:metadata] || %{}
    }

    case post("/subaccount", body) do
      {:ok, %{"status" => true, "data" => data}} ->
        Logger.info("Paystack: Subaccount created with code #{data["subaccount_code"]}")
        {:ok, normalize_subaccount(data)}

      {:ok, %{"status" => false, "message" => message}} ->
        Logger.error("Paystack: Failed to create subaccount - #{message}")
        {:error, message}

      {:error, reason} ->
        Logger.error("Paystack: API error creating subaccount - #{inspect(reason)}")
        {:error, reason}
    end
  end

  @doc """
  Retrieves a subaccount by its code.

  ## Parameters
  - `subaccount_code` - The subaccount code (e.g., "ACCT_xxxxx")

  ## Returns
  - `{:ok, subaccount}` - Subaccount details
  - `{:error, reason}` - Error
  """
  def get_subaccount(subaccount_code) do
    Logger.info("Paystack: Fetching subaccount #{subaccount_code}")

    case get("/subaccount/#{subaccount_code}") do
      {:ok, %{"status" => true, "data" => data}} ->
        {:ok, normalize_subaccount(data)}

      {:ok, %{"status" => false, "message" => message}} ->
        {:error, message}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Updates an existing subaccount.

  ## Parameters
  - `subaccount_code` - The subaccount code to update
  - `params` - Map of fields to update

  ## Returns
  - `{:ok, subaccount}` - Updated subaccount
  - `{:error, reason}` - Error
  """
  def update_subaccount(subaccount_code, params) do
    Logger.info("Paystack: Updating subaccount #{subaccount_code}")

    body = Map.take(params, [
      :business_name,
      :settlement_bank,
      :account_number,
      :active,
      :percentage_charge,
      :description,
      :primary_contact_email,
      :primary_contact_phone,
      :metadata
    ])

    case put("/subaccount/#{subaccount_code}", body) do
      {:ok, %{"status" => true, "data" => data}} ->
        Logger.info("Paystack: Subaccount #{subaccount_code} updated")
        {:ok, normalize_subaccount(data)}

      {:ok, %{"status" => false, "message" => message}} ->
        {:error, message}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Lists available banks for subaccount creation.

  ## Parameters
  - `country` - Country code ("ghana" or "nigeria")
  - `opts` - Options:
    - `:pay_with_bank` - Filter banks supporting pay with bank
    - `:use_cursor` - Use cursor for pagination

  ## Returns
  - `{:ok, banks}` - List of banks with codes and names
  - `{:error, reason}` - Error
  """
  def list_banks(country, opts \\ []) do
    params =
      %{country: country}
      |> maybe_add(:pay_with_bank, opts[:pay_with_bank])
      |> maybe_add(:use_cursor, opts[:use_cursor])

    case get("/bank", params) do
      {:ok, %{"status" => true, "data" => data}} ->
        banks = Enum.map(data, fn bank ->
          %{
            name: bank["name"],
            code: bank["code"],
            type: bank["type"],
            currency: bank["currency"]
          }
        end)
        {:ok, banks}

      {:ok, %{"status" => false, "message" => message}} ->
        {:error, message}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Verifies a bank account number.

  ## Parameters
  - `account_number` - The account number to verify
  - `bank_code` - The bank code

  ## Returns
  - `{:ok, account}` - Account details with name
  - `{:error, reason}` - Verification failed
  """
  def verify_account_number(account_number, bank_code) do
    Logger.info("Paystack: Verifying account #{account_number} at bank #{bank_code}")

    params = %{
      account_number: account_number,
      bank_code: bank_code
    }

    case get("/bank/resolve", params) do
      {:ok, %{"status" => true, "data" => data}} ->
        {:ok, %{
          account_number: data["account_number"],
          account_name: data["account_name"],
          bank_id: data["bank_id"]
        }}

      {:ok, %{"status" => false, "message" => message}} ->
        {:error, message}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # ============================================================================
  # Transaction Management
  # ============================================================================

  @doc """
  Initializes a transaction with split payment configuration.

  ## Parameters
  - `params` - Map containing:
    - `:email` (required) - Customer email
    - `:amount` (required) - Amount in smallest currency unit (pesewas/kobo)
    - `:currency` (optional) - Currency code (default: "GHS")
    - `:reference` (optional) - Unique transaction reference
    - `:callback_url` (optional) - URL to redirect after payment
    - `:metadata` (optional) - Additional metadata
    - `:split` (optional) - Split configuration for commission distribution
    - `:subaccount` (optional) - Single subaccount code for simple split
    - `:channels` (optional) - Allowed payment channels

  ## Split Configuration
  For multi-party splits, provide a `split` map:
  ```
  %{
    type: "flat",  # or "percentage"
    bearer_type: "account",  # main account pays Paystack fees
    subaccounts: [
      %{subaccount: "ACCT_agent", share: 15000},   # 150.00 GHS to agent
      %{subaccount: "ACCT_broker", share: 1500}    # 15.00 GHS to broker
    ]
  }
  ```

  ## Returns
  - `{:ok, transaction}` - Contains `authorization_url` and `reference`
  - `{:error, reason}` - Error

  ## Example
      initialize_transaction(%{
        email: "customer@example.com",
        amount: 100000,  # 1000.00 GHS
        currency: "GHS",
        reference: "POL-20240115-ABC123",
        split: %{
          type: "flat",
          bearer_type: "account",
          subaccounts: [
            %{subaccount: "ACCT_agent", share: 15000},
            %{subaccount: "ACCT_broker", share: 1500}
          ]
        }
      })
  """
  def initialize_transaction(params) do
    Logger.info("Paystack: Initializing transaction for #{params[:email]}, amount: #{params[:amount]}")

    body = %{
      email: params[:email],
      amount: params[:amount],
      currency: params[:currency] || "GHS",
      reference: params[:reference],
      callback_url: params[:callback_url],
      metadata: params[:metadata] || %{},
      channels: params[:channels]
    }

    # Add split configuration if provided
    body =
      cond do
        params[:split] ->
          Map.put(body, :split, params[:split])

        params[:subaccount] ->
          body
          |> Map.put(:subaccount, params[:subaccount])
          |> Map.put(:bearer, params[:bearer] || "account")

        true ->
          body
      end

    case post("/transaction/initialize", body) do
      {:ok, %{"status" => true, "data" => data}} ->
        Logger.info("Paystack: Transaction initialized with reference #{data["reference"]}")

        {:ok, %{
          authorization_url: data["authorization_url"],
          access_code: data["access_code"],
          reference: data["reference"]
        }}

      {:ok, %{"status" => false, "message" => message}} ->
        Logger.error("Paystack: Failed to initialize transaction - #{message}")
        {:error, message}

      {:error, reason} ->
        Logger.error("Paystack: API error initializing transaction - #{inspect(reason)}")
        {:error, reason}
    end
  end

  @doc """
  Verifies a transaction by its reference.

  ## Parameters
  - `reference` - The transaction reference

  ## Returns
  - `{:ok, transaction}` - Transaction details including status
  - `{:error, reason}` - Error

  ## Transaction Statuses
  - `:success` - Payment completed successfully
  - `:failed` - Payment failed
  - `:abandoned` - Customer abandoned payment
  - `:pending` - Payment still processing
  """
  def verify_transaction(reference) do
    Logger.info("Paystack: Verifying transaction #{reference}")

    case get("/transaction/verify/#{reference}") do
      {:ok, %{"status" => true, "data" => data}} ->
        transaction = normalize_transaction(data)
        Logger.info("Paystack: Transaction #{reference} status: #{transaction.status}")
        {:ok, transaction}

      {:ok, %{"status" => false, "message" => message}} ->
        Logger.error("Paystack: Failed to verify transaction #{reference} - #{message}")
        {:error, message}

      {:error, reason} ->
        Logger.error("Paystack: API error verifying transaction - #{inspect(reason)}")
        {:error, reason}
    end
  end

  @doc """
  Gets a transaction by its ID.

  ## Parameters
  - `transaction_id` - The Paystack transaction ID

  ## Returns
  - `{:ok, transaction}` - Transaction details
  - `{:error, reason}` - Error
  """
  def get_transaction(transaction_id) do
    Logger.info("Paystack: Fetching transaction #{transaction_id}")

    case get("/transaction/#{transaction_id}") do
      {:ok, %{"status" => true, "data" => data}} ->
        {:ok, normalize_transaction(data)}

      {:ok, %{"status" => false, "message" => message}} ->
        {:error, message}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Charges an authorization for recurring payments.

  ## Parameters
  - `authorization_code` - The authorization code from a previous successful transaction
  - `params` - Map containing:
    - `:email` (required) - Customer email
    - `:amount` (required) - Amount in smallest currency unit
    - `:reference` (optional) - Unique reference
    - `:currency` (optional) - Currency code

  ## Returns
  - `{:ok, transaction}` - Transaction details
  - `{:error, reason}` - Error
  """
  def charge_authorization(authorization_code, params) do
    Logger.info("Paystack: Charging authorization for #{params[:email]}")

    body = %{
      authorization_code: authorization_code,
      email: params[:email],
      amount: params[:amount],
      reference: params[:reference],
      currency: params[:currency] || "GHS",
      metadata: params[:metadata] || %{}
    }

    case post("/transaction/charge_authorization", body) do
      {:ok, %{"status" => true, "data" => data}} ->
        {:ok, normalize_transaction(data)}

      {:ok, %{"status" => false, "message" => message}} ->
        {:error, message}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # ============================================================================
  # Split Payment Configuration
  # ============================================================================

  @doc """
  Creates a split configuration for reusable commission splits.

  ## Parameters
  - `params` - Map containing:
    - `:name` (required) - Name of the split
    - `:type` (required) - "flat" or "percentage"
    - `:currency` (required) - Currency code
    - `:subaccounts` (required) - List of subaccount shares
    - `:bearer_type` (optional) - "subaccount", "account", or "all-proportional"
    - `:bearer_subaccount` (optional) - Subaccount to bear fees

  ## Returns
  - `{:ok, split}` - Created split configuration
  - `{:error, reason}` - Error
  """
  def create_split(params) do
    Logger.info("Paystack: Creating split configuration #{params[:name]}")

    body = %{
      name: params[:name],
      type: params[:type],
      currency: params[:currency],
      subaccounts: params[:subaccounts],
      bearer_type: params[:bearer_type] || "account",
      bearer_subaccount: params[:bearer_subaccount]
    }

    case post("/split", body) do
      {:ok, %{"status" => true, "data" => data}} ->
        Logger.info("Paystack: Split created with ID #{data["id"]}")
        {:ok, normalize_split(data)}

      {:ok, %{"status" => false, "message" => message}} ->
        {:error, message}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Retrieves a split configuration by ID.
  """
  def get_split(split_id) do
    case get("/split/#{split_id}") do
      {:ok, %{"status" => true, "data" => data}} ->
        {:ok, normalize_split(data)}

      {:ok, %{"status" => false, "message" => message}} ->
        {:error, message}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Updates a split configuration.
  """
  def update_split(split_id, params) do
    body = Map.take(params, [:name, :active, :bearer_type, :bearer_subaccount])

    case put("/split/#{split_id}", body) do
      {:ok, %{"status" => true, "data" => data}} ->
        {:ok, normalize_split(data)}

      {:ok, %{"status" => false, "message" => message}} ->
        {:error, message}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Adds a subaccount to an existing split.
  """
  def add_split_subaccount(split_id, subaccount_code, share) do
    body = %{
      subaccount: subaccount_code,
      share: share
    }

    case post("/split/#{split_id}/subaccount/add", body) do
      {:ok, %{"status" => true, "data" => data}} ->
        {:ok, normalize_split(data)}

      {:ok, %{"status" => false, "message" => message}} ->
        {:error, message}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Removes a subaccount from a split.
  """
  def remove_split_subaccount(split_id, subaccount_code) do
    body = %{subaccount: subaccount_code}

    case post("/split/#{split_id}/subaccount/remove", body) do
      {:ok, %{"status" => true, "data" => data}} ->
        {:ok, normalize_split(data)}

      {:ok, %{"status" => false, "message" => message}} ->
        {:error, message}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # ============================================================================
  # Refunds
  # ============================================================================

  @doc """
  Initiates a refund for a transaction.

  ## Parameters
  - `transaction_reference` - Reference of the transaction to refund
  - `params` - Map containing:
    - `:amount` (optional) - Amount to refund (partial refund). If omitted, full refund.
    - `:currency` (optional) - Currency code
    - `:customer_note` (optional) - Note to customer
    - `:merchant_note` (optional) - Internal note

  ## Returns
  - `{:ok, refund}` - Refund details
  - `{:error, reason}` - Error
  """
  def create_refund(transaction_reference, params \\ %{}) do
    Logger.info("Paystack: Creating refund for transaction #{transaction_reference}")

    body =
      %{transaction: transaction_reference}
      |> maybe_add(:amount, params[:amount])
      |> maybe_add(:currency, params[:currency])
      |> maybe_add(:customer_note, params[:customer_note])
      |> maybe_add(:merchant_note, params[:merchant_note])

    case post("/refund", body) do
      {:ok, %{"status" => true, "data" => data}} ->
        Logger.info("Paystack: Refund created with ID #{data["id"]}")
        {:ok, normalize_refund(data)}

      {:ok, %{"status" => false, "message" => message}} ->
        {:error, message}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Gets the status of a refund.
  """
  def get_refund(refund_id) do
    case get("/refund/#{refund_id}") do
      {:ok, %{"status" => true, "data" => data}} ->
        {:ok, normalize_refund(data)}

      {:ok, %{"status" => false, "message" => message}} ->
        {:error, message}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # ============================================================================
  # Webhook Verification
  # ============================================================================

  @doc """
  Verifies a webhook signature from Paystack.

  Paystack signs webhook payloads using HMAC SHA512 with your secret key.
  Always verify webhooks to ensure they're genuinely from Paystack.

  ## Parameters
  - `payload` - The raw request body (as a string, not parsed JSON)
  - `signature` - The X-Paystack-Signature header value

  ## Returns
  - `true` if signature is valid
  - `false` if signature is invalid

  ## Example
      signature = get_req_header(conn, "x-paystack-signature") |> List.first()
      raw_body = read_body(conn)

      if Paystack.verify_webhook_signature(raw_body, signature) do
        process_webhook(Jason.decode!(raw_body))
      else
        {:error, :invalid_signature}
      end
  """
  def verify_webhook_signature(payload, signature) when is_binary(payload) and is_binary(signature) do
    secret = get_secret_key()

    computed_signature =
      :crypto.mac(:hmac, :sha512, secret, payload)
      |> Base.encode16(case: :lower)

    Plug.Crypto.secure_compare(computed_signature, String.downcase(signature))
  end

  def verify_webhook_signature(_, _), do: false

  @doc """
  Parses and validates a webhook event.

  ## Parameters
  - `payload` - The webhook payload (map or raw JSON string)

  ## Returns
  - `{:ok, event}` - Normalized event data
  - `{:error, :invalid_json}` - Invalid JSON string
  - `{:error, :missing_event_type}` - Event type not present
  - `{:error, :invalid_payload}` - Invalid payload format
  """
  def parse_webhook_event(payload) when is_map(payload) do
    event_type = payload["event"]

    case event_type do
      "charge.success" ->
        {:ok, %{
          event: :charge_success,
          data: normalize_transaction(payload["data"])
        }}

      "charge.failed" ->
        {:ok, %{
          event: :charge_failed,
          data: normalize_transaction(payload["data"])
        }}

      "transfer.success" ->
        {:ok, %{
          event: :transfer_success,
          data: normalize_transfer(payload["data"])
        }}

      "transfer.failed" ->
        {:ok, %{
          event: :transfer_failed,
          data: normalize_transfer(payload["data"])
        }}

      "refund.processed" ->
        {:ok, %{
          event: :refund_processed,
          data: normalize_refund(payload["data"])
        }}

      "refund.failed" ->
        {:ok, %{
          event: :refund_failed,
          data: normalize_refund(payload["data"])
        }}

      nil ->
        {:error, :missing_event_type}

      _ ->
        {:ok, %{
          event: String.to_atom(String.replace(event_type, ".", "_")),
          data: payload["data"]
        }}
    end
  end

  # Handle raw JSON string input (from webhook controller)
  def parse_webhook_event(payload) when is_binary(payload) do
    case Jason.decode(payload) do
      {:ok, map} -> parse_webhook_event(map)
      {:error, _} -> {:error, :invalid_json}
    end
  end

  def parse_webhook_event(_), do: {:error, :invalid_payload}

  # ============================================================================
  # Private HTTP Functions
  # ============================================================================

  defp get(path, params \\ %{}) do
    url = build_url(path, params)
    headers = build_headers()

    case Req.get(url, headers: headers) do
      {:ok, %Req.Response{status: status, body: body}} when status in 200..299 ->
        {:ok, body}

      {:ok, %Req.Response{status: status, body: body}} ->
        Logger.error("Paystack API error: #{status} - #{inspect(body)}")
        {:error, %{status: status, body: body}}

      {:error, reason} ->
        Logger.error("Paystack HTTP error: #{inspect(reason)}")
        {:error, reason}
    end
  end

  defp post(path, payload) do
    url = build_url(path)
    headers = build_headers()

    case Req.post(url, headers: headers, json: payload) do
      {:ok, %Req.Response{status: status, body: body}} when status in 200..299 ->
        {:ok, body}

      {:ok, %Req.Response{status: status, body: body}} ->
        Logger.error("Paystack API error: #{status} - #{inspect(body)}")
        {:error, %{status: status, body: body}}

      {:error, reason} ->
        Logger.error("Paystack HTTP error: #{inspect(reason)}")
        {:error, reason}
    end
  end

  defp put(path, payload) do
    url = build_url(path)
    headers = build_headers()

    case Req.put(url, headers: headers, json: payload) do
      {:ok, %Req.Response{status: status, body: body}} when status in 200..299 ->
        {:ok, body}

      {:ok, %Req.Response{status: status, body: body}} ->
        Logger.error("Paystack API error: #{status} - #{inspect(body)}")
        {:error, %{status: status, body: body}}

      {:error, reason} ->
        Logger.error("Paystack HTTP error: #{inspect(reason)}")
        {:error, reason}
    end
  end

  defp build_url(path, params \\ %{}) do
    base = "#{@base_url}#{path}"

    if map_size(params) > 0 do
      query = URI.encode_query(params)
      "#{base}?#{query}"
    else
      base
    end
  end

  defp build_headers do
    [
      {"Authorization", "Bearer #{get_secret_key()}"},
      {"Content-Type", "application/json"},
      {"Accept", "application/json"}
    ]
  end

  defp get_secret_key do
    Application.get_env(:insurledger, :paystack)[:secret_key] ||
      System.get_env("PAYSTACK_SECRET_KEY") ||
      raise "PAYSTACK_SECRET_KEY not configured"
  end

  # ============================================================================
  # Private Normalization Functions
  # ============================================================================

  defp normalize_subaccount(data) do
    %{
      id: data["id"],
      subaccount_code: data["subaccount_code"],
      business_name: data["business_name"],
      description: data["description"],
      primary_contact_email: data["primary_contact_email"],
      primary_contact_phone: data["primary_contact_phone"],
      settlement_bank: data["settlement_bank"],
      bank_name: get_in(data, ["settlement_bank_name"]) || get_in(data, ["bank", "name"]),
      account_number: data["account_number"],
      currency: data["currency"],
      percentage_charge: data["percentage_charge"],
      is_verified: data["is_verified"],
      active: data["active"],
      metadata: data["metadata"] || %{},
      created_at: parse_datetime(data["createdAt"] || data["created_at"]),
      updated_at: parse_datetime(data["updatedAt"] || data["updated_at"])
    }
  end

  defp normalize_transaction(data) do
    %{
      id: data["id"],
      reference: data["reference"],
      amount: data["amount"],
      currency: data["currency"],
      status: normalize_transaction_status(data["status"]),
      gateway_response: data["gateway_response"],
      paid_at: parse_datetime(data["paid_at"]),
      created_at: parse_datetime(data["created_at"]),
      channel: data["channel"],
      ip_address: data["ip_address"],
      customer: normalize_customer(data["customer"]),
      authorization: normalize_authorization(data["authorization"]),
      metadata: data["metadata"] || %{},
      fees: data["fees"],
      fees_split: data["fees_split"],
      subaccount: data["subaccount"],
      split: data["split"]
    }
  end

  defp normalize_customer(nil), do: nil
  defp normalize_customer(data) do
    %{
      id: data["id"],
      email: data["email"],
      customer_code: data["customer_code"],
      first_name: data["first_name"],
      last_name: data["last_name"],
      phone: data["phone"]
    }
  end

  defp normalize_authorization(nil), do: nil
  defp normalize_authorization(data) do
    %{
      authorization_code: data["authorization_code"],
      bin: data["bin"],
      last4: data["last4"],
      exp_month: data["exp_month"],
      exp_year: data["exp_year"],
      channel: data["channel"],
      card_type: data["card_type"],
      bank: data["bank"],
      country_code: data["country_code"],
      brand: data["brand"],
      reusable: data["reusable"],
      signature: data["signature"],
      account_name: data["account_name"]
    }
  end

  defp normalize_split(data) do
    %{
      id: data["id"],
      name: data["name"],
      type: data["type"],
      currency: data["currency"],
      active: data["active"],
      bearer_type: data["bearer_type"],
      bearer_subaccount: data["bearer_subaccount"],
      subaccounts: Enum.map(data["subaccounts"] || [], fn sub ->
        %{
          subaccount_code: sub["subaccount"]["subaccount_code"],
          share: sub["share"]
        }
      end),
      total_subaccounts: data["total_subaccounts"],
      created_at: parse_datetime(data["createdAt"] || data["created_at"]),
      updated_at: parse_datetime(data["updatedAt"] || data["updated_at"])
    }
  end

  defp normalize_refund(data) do
    %{
      id: data["id"],
      transaction_reference: get_in(data, ["transaction", "reference"]),
      amount: data["amount"],
      currency: data["currency"],
      status: normalize_refund_status(data["status"]),
      customer_note: data["customer_note"],
      merchant_note: data["merchant_note"],
      deducted_amount: data["deducted_amount"],
      created_at: parse_datetime(data["createdAt"] || data["created_at"])
    }
  end

  defp normalize_transfer(data) do
    %{
      id: data["id"],
      reference: data["reference"],
      amount: data["amount"],
      currency: data["currency"],
      status: normalize_transfer_status(data["status"]),
      recipient: data["recipient"],
      reason: data["reason"],
      transferred_at: parse_datetime(data["transferred_at"]),
      created_at: parse_datetime(data["createdAt"] || data["created_at"])
    }
  end

  defp normalize_transaction_status("success"), do: :success
  defp normalize_transaction_status("failed"), do: :failed
  defp normalize_transaction_status("abandoned"), do: :abandoned
  defp normalize_transaction_status("pending"), do: :pending
  defp normalize_transaction_status("reversed"), do: :reversed
  defp normalize_transaction_status(_), do: :unknown

  defp normalize_refund_status("processed"), do: :processed
  defp normalize_refund_status("pending"), do: :pending
  defp normalize_refund_status("failed"), do: :failed
  defp normalize_refund_status(_), do: :unknown

  defp normalize_transfer_status("success"), do: :success
  defp normalize_transfer_status("pending"), do: :pending
  defp normalize_transfer_status("failed"), do: :failed
  defp normalize_transfer_status("reversed"), do: :reversed
  defp normalize_transfer_status(_), do: :unknown

  defp parse_datetime(nil), do: nil
  defp parse_datetime(datetime) when is_binary(datetime) do
    case DateTime.from_iso8601(datetime) do
      {:ok, dt, _} -> dt
      _ -> nil
    end
  end
  defp parse_datetime(_), do: nil

  defp maybe_add(map, _key, nil), do: map
  defp maybe_add(map, key, value), do: Map.put(map, key, value)
end
