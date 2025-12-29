defmodule InsurLedger.PaymentRails.MtnMomoTest do
  @moduledoc """
  Comprehensive tests for MTN MoMo API integration.

  Tests cover:
  - OAuth 2.0 token management
  - Collection API (Request to Pay)
  - Disbursement API (Transfer)
  - Account validation
  - Callback processing
  - Error handling
  """

  use InsurLedger.DataCase, async: true

  alias InsurLedger.PaymentRails.MtnMomo
  alias InsurLedger.PaymentRails.MtnMomo.{Token, Transaction}

  import Mox

  # Setup Mox for HTTP client
  setup :verify_on_exit!

  describe "configuration" do
    test "returns configuration from application env" do
      config = MtnMomo.config()

      assert is_map(config)
      assert Map.has_key?(config, :environment)
      assert config.environment in [:sandbox, :production]
    end

    test "sandbox environment uses sandbox base URL" do
      assert MtnMomo.base_url(:sandbox) == "https://sandbox.momodeveloper.mtn.com"
    end

    test "production environment uses production base URL" do
      assert MtnMomo.base_url(:production) == "https://momoapi.mtn.com"
    end
  end

  describe "token management" do
    test "create_access_token/1 returns valid token for collection product" do
      # Mock successful token response
      expect(InsurLedger.HttpClientMock, :post, fn url, body, headers ->
        assert String.contains?(url, "/collection/token/")
        assert Enum.any?(headers, fn {k, _} -> k == "Authorization" end)

        {:ok, %{
          status: 200,
          body: %{
            "access_token" => "test_token_12345",
            "token_type" => "Bearer",
            "expires_in" => 3600
          }
        }}
      end)

      assert {:ok, %Token{} = token} = MtnMomo.create_access_token(:collection)
      assert token.access_token == "test_token_12345"
      assert token.token_type == "Bearer"
      assert token.expires_in == 3600
      assert token.product == :collection
    end

    test "create_access_token/1 returns valid token for disbursement product" do
      expect(InsurLedger.HttpClientMock, :post, fn url, _body, _headers ->
        assert String.contains?(url, "/disbursement/token/")

        {:ok, %{
          status: 200,
          body: %{
            "access_token" => "disbursement_token_67890",
            "token_type" => "Bearer",
            "expires_in" => 3600
          }
        }}
      end)

      assert {:ok, %Token{} = token} = MtnMomo.create_access_token(:disbursement)
      assert token.access_token == "disbursement_token_67890"
      assert token.product == :disbursement
    end

    test "create_access_token/1 returns error on invalid credentials" do
      expect(InsurLedger.HttpClientMock, :post, fn _url, _body, _headers ->
        {:ok, %{
          status: 401,
          body: %{"error" => "Unauthorized"}
        }}
      end)

      assert {:error, :unauthorized} = MtnMomo.create_access_token(:collection)
    end

    test "token_valid?/1 returns true for non-expired token" do
      token = %Token{
        access_token: "valid_token",
        expires_at: DateTime.add(DateTime.utc_now(), 3600, :second)
      }

      assert MtnMomo.token_valid?(token)
    end

    test "token_valid?/1 returns false for expired token" do
      token = %Token{
        access_token: "expired_token",
        expires_at: DateTime.add(DateTime.utc_now(), -60, :second)
      }

      refute MtnMomo.token_valid?(token)
    end
  end

  describe "request_to_pay/2 (Collection)" do
    setup do
      token = %Token{
        access_token: "valid_collection_token",
        token_type: "Bearer",
        expires_at: DateTime.add(DateTime.utc_now(), 3600, :second),
        product: :collection
      }

      {:ok, token: token}
    end

    test "initiates payment request successfully", %{token: token} do
      expect(InsurLedger.HttpClientMock, :post, fn url, body, headers ->
        assert String.contains?(url, "/collection/v1_0/requesttopay")

        # Verify headers
        assert Enum.any?(headers, fn {k, v} -> k == "Authorization" && String.starts_with?(v, "Bearer") end)
        assert Enum.any?(headers, fn {k, _} -> k == "X-Reference-Id" end)
        assert Enum.any?(headers, fn {k, v} -> k == "X-Target-Environment" && v in ["sandbox", "production"] end)

        # Verify body
        decoded = Jason.decode!(body)
        assert decoded["amount"] == "10000"
        assert decoded["currency"] == "GHS"
        assert decoded["payer"]["partyIdType"] == "MSISDN"

        {:ok, %{status: 202, body: ""}}
      end)

      params = %{
        amount: 10000,  # 100 GHS in pesewas
        currency: "GHS",
        payer_phone: "+233241234567",
        payer_message: "Payment for Order #123",
        payee_note: "Thanks for your purchase",
        external_id: "order_123"
      }

      assert {:ok, %Transaction{} = txn} = MtnMomo.request_to_pay(params, token)
      assert txn.reference_id != nil
      assert txn.status == :pending
      assert txn.type == :collection
      assert txn.amount == 10000
    end

    test "returns error for invalid phone number", %{token: token} do
      params = %{
        amount: 10000,
        currency: "GHS",
        payer_phone: "invalid",
        external_id: "order_123"
      }

      assert {:error, :invalid_phone_number} = MtnMomo.request_to_pay(params, token)
    end

    test "returns error for zero amount", %{token: token} do
      params = %{
        amount: 0,
        currency: "GHS",
        payer_phone: "+233241234567",
        external_id: "order_123"
      }

      assert {:error, :invalid_amount} = MtnMomo.request_to_pay(params, token)
    end

    test "handles API error response", %{token: token} do
      expect(InsurLedger.HttpClientMock, :post, fn _url, _body, _headers ->
        {:ok, %{
          status: 500,
          body: %{
            "code" => "INTERNAL_PROCESSING_ERROR",
            "message" => "An internal error occurred"
          }
        }}
      end)

      params = %{
        amount: 10000,
        currency: "GHS",
        payer_phone: "+233241234567",
        external_id: "order_123"
      }

      assert {:error, {:api_error, "INTERNAL_PROCESSING_ERROR", _}} = MtnMomo.request_to_pay(params, token)
    end
  end

  describe "get_request_to_pay_status/2" do
    setup do
      token = %Token{
        access_token: "valid_collection_token",
        expires_at: DateTime.add(DateTime.utc_now(), 3600, :second),
        product: :collection
      }

      {:ok, token: token}
    end

    test "returns successful transaction status", %{token: token} do
      reference_id = Ecto.UUID.generate()

      expect(InsurLedger.HttpClientMock, :get, fn url, headers ->
        assert String.contains?(url, "/collection/v1_0/requesttopay/#{reference_id}")
        assert Enum.any?(headers, fn {k, _} -> k == "Authorization" end)

        {:ok, %{
          status: 200,
          body: %{
            "amount" => "10000",
            "currency" => "GHS",
            "financialTransactionId" => "ft_123456",
            "externalId" => "order_123",
            "payer" => %{
              "partyIdType" => "MSISDN",
              "partyId" => "233241234567"
            },
            "status" => "SUCCESSFUL",
            "reason" => nil
          }
        }}
      end)

      assert {:ok, %Transaction{} = txn} = MtnMomo.get_request_to_pay_status(reference_id, token)
      assert txn.status == :successful
      assert txn.financial_transaction_id == "ft_123456"
    end

    test "returns failed transaction status", %{token: token} do
      reference_id = Ecto.UUID.generate()

      expect(InsurLedger.HttpClientMock, :get, fn _url, _headers ->
        {:ok, %{
          status: 200,
          body: %{
            "status" => "FAILED",
            "reason" => %{
              "code" => "PAYER_NOT_FOUND",
              "message" => "Payer not found"
            }
          }
        }}
      end)

      assert {:ok, %Transaction{} = txn} = MtnMomo.get_request_to_pay_status(reference_id, token)
      assert txn.status == :failed
      assert txn.failure_reason == "PAYER_NOT_FOUND"
    end

    test "returns pending transaction status", %{token: token} do
      reference_id = Ecto.UUID.generate()

      expect(InsurLedger.HttpClientMock, :get, fn _url, _headers ->
        {:ok, %{
          status: 200,
          body: %{
            "status" => "PENDING"
          }
        }}
      end)

      assert {:ok, %Transaction{} = txn} = MtnMomo.get_request_to_pay_status(reference_id, token)
      assert txn.status == :pending
    end

    test "returns error for non-existent transaction", %{token: token} do
      reference_id = Ecto.UUID.generate()

      expect(InsurLedger.HttpClientMock, :get, fn _url, _headers ->
        {:ok, %{
          status: 404,
          body: %{
            "code" => "RESOURCE_NOT_FOUND",
            "message" => "Requested resource was not found"
          }
        }}
      end)

      assert {:error, :not_found} = MtnMomo.get_request_to_pay_status(reference_id, token)
    end
  end

  describe "transfer/2 (Disbursement)" do
    setup do
      token = %Token{
        access_token: "valid_disbursement_token",
        token_type: "Bearer",
        expires_at: DateTime.add(DateTime.utc_now(), 3600, :second),
        product: :disbursement
      }

      {:ok, token: token}
    end

    test "initiates transfer successfully", %{token: token} do
      expect(InsurLedger.HttpClientMock, :post, fn url, body, headers ->
        assert String.contains?(url, "/disbursement/v1_0/transfer")

        # Verify headers
        assert Enum.any?(headers, fn {k, v} -> k == "Authorization" && String.starts_with?(v, "Bearer") end)
        assert Enum.any?(headers, fn {k, _} -> k == "X-Reference-Id" end)

        # Verify body
        decoded = Jason.decode!(body)
        assert decoded["amount"] == "5000"
        assert decoded["currency"] == "GHS"
        assert decoded["payee"]["partyIdType"] == "MSISDN"

        {:ok, %{status: 202, body: ""}}
      end)

      params = %{
        amount: 5000,  # 50 GHS in pesewas
        currency: "GHS",
        payee_phone: "+233241234567",
        payer_message: "Withdrawal",
        payee_note: "Your funds",
        external_id: "withdrawal_456"
      }

      assert {:ok, %Transaction{} = txn} = MtnMomo.transfer(params, token)
      assert txn.reference_id != nil
      assert txn.status == :pending
      assert txn.type == :disbursement
    end

    test "returns error for insufficient balance", %{token: token} do
      expect(InsurLedger.HttpClientMock, :post, fn _url, _body, _headers ->
        {:ok, %{
          status: 400,
          body: %{
            "code" => "NOT_ENOUGH_FUNDS",
            "message" => "Not enough funds on payer account"
          }
        }}
      end)

      params = %{
        amount: 1_000_000_00,  # 1 million GHS
        currency: "GHS",
        payee_phone: "+233241234567",
        external_id: "big_withdrawal"
      }

      assert {:error, {:api_error, "NOT_ENOUGH_FUNDS", _}} = MtnMomo.transfer(params, token)
    end
  end

  describe "get_transfer_status/2" do
    setup do
      token = %Token{
        access_token: "valid_disbursement_token",
        expires_at: DateTime.add(DateTime.utc_now(), 3600, :second),
        product: :disbursement
      }

      {:ok, token: token}
    end

    test "returns successful transfer status", %{token: token} do
      reference_id = Ecto.UUID.generate()

      expect(InsurLedger.HttpClientMock, :get, fn url, _headers ->
        assert String.contains?(url, "/disbursement/v1_0/transfer/#{reference_id}")

        {:ok, %{
          status: 200,
          body: %{
            "amount" => "5000",
            "currency" => "GHS",
            "financialTransactionId" => "ft_789012",
            "externalId" => "withdrawal_456",
            "payee" => %{
              "partyIdType" => "MSISDN",
              "partyId" => "233241234567"
            },
            "status" => "SUCCESSFUL"
          }
        }}
      end)

      assert {:ok, %Transaction{} = txn} = MtnMomo.get_transfer_status(reference_id, token)
      assert txn.status == :successful
      assert txn.financial_transaction_id == "ft_789012"
    end
  end

  describe "validate_account_holder/2" do
    setup do
      token = %Token{
        access_token: "valid_token",
        expires_at: DateTime.add(DateTime.utc_now(), 3600, :second),
        product: :collection
      }

      {:ok, token: token}
    end

    test "returns active for valid account", %{token: token} do
      phone = "+233241234567"

      expect(InsurLedger.HttpClientMock, :get, fn url, _headers ->
        assert String.contains?(url, "/accountholder/msisdn/233241234567/active")

        {:ok, %{status: 200, body: %{"result" => true}}}
      end)

      assert {:ok, :active} = MtnMomo.validate_account_holder(phone, token)
    end

    test "returns inactive for invalid account", %{token: token} do
      phone = "+233241234567"

      expect(InsurLedger.HttpClientMock, :get, fn _url, _headers ->
        {:ok, %{status: 200, body: %{"result" => false}}}
      end)

      assert {:ok, :inactive} = MtnMomo.validate_account_holder(phone, token)
    end

    test "returns not_found for non-existent account", %{token: token} do
      phone = "+233241234567"

      expect(InsurLedger.HttpClientMock, :get, fn _url, _headers ->
        {:ok, %{status: 404, body: %{}}}
      end)

      assert {:error, :not_found} = MtnMomo.validate_account_holder(phone, token)
    end
  end

  describe "get_account_balance/1" do
    setup do
      token = %Token{
        access_token: "valid_token",
        expires_at: DateTime.add(DateTime.utc_now(), 3600, :second),
        product: :collection
      }

      {:ok, token: token}
    end

    test "returns account balance", %{token: token} do
      expect(InsurLedger.HttpClientMock, :get, fn url, _headers ->
        assert String.contains?(url, "/account/balance")

        {:ok, %{
          status: 200,
          body: %{
            "availableBalance" => "150000",
            "currency" => "GHS"
          }
        }}
      end)

      assert {:ok, balance} = MtnMomo.get_account_balance(token)
      assert balance.available_balance == 150_000
      assert balance.currency == "GHS"
    end
  end

  describe "process_callback/1" do
    test "processes successful payment callback" do
      payload = %{
        "referenceId" => "abc-123-def",
        "status" => "SUCCESSFUL",
        "financialTransactionId" => "ft_999",
        "externalId" => "order_123"
      }

      assert {:ok, %Transaction{} = txn} = MtnMomo.process_callback(payload)
      assert txn.reference_id == "abc-123-def"
      assert txn.status == :successful
      assert txn.financial_transaction_id == "ft_999"
    end

    test "processes failed payment callback" do
      payload = %{
        "referenceId" => "abc-123-def",
        "status" => "FAILED",
        "reason" => %{
          "code" => "PAYER_LIMIT_REACHED",
          "message" => "Payer limit reached"
        }
      }

      assert {:ok, %Transaction{} = txn} = MtnMomo.process_callback(payload)
      assert txn.status == :failed
      assert txn.failure_reason == "PAYER_LIMIT_REACHED"
    end

    test "returns error for invalid callback payload" do
      payload = %{"invalid" => "data"}

      assert {:error, :invalid_callback} = MtnMomo.process_callback(payload)
    end
  end

  describe "phone number formatting" do
    test "formats Ghana phone number correctly" do
      assert MtnMomo.format_phone("+233241234567") == "233241234567"
      assert MtnMomo.format_phone("233241234567") == "233241234567"
      assert MtnMomo.format_phone("0241234567") == "233241234567"
      assert MtnMomo.format_phone("241234567") == "233241234567"
    end

    test "validates MTN Ghana prefixes" do
      # Valid MTN prefixes: 24, 54, 55, 59
      assert MtnMomo.valid_mtn_number?("+233241234567")
      assert MtnMomo.valid_mtn_number?("+233541234567")
      assert MtnMomo.valid_mtn_number?("+233551234567")
      assert MtnMomo.valid_mtn_number?("+233591234567")

      # Invalid: Vodafone (20, 50), AirtelTigo (26, 27, 56, 57)
      refute MtnMomo.valid_mtn_number?("+233201234567")
      refute MtnMomo.valid_mtn_number?("+233261234567")
    end
  end

  describe "amount conversion" do
    test "converts pesewas to GHS string for API" do
      assert MtnMomo.format_amount(10000) == "10000"
      assert MtnMomo.format_amount(100) == "100"
      assert MtnMomo.format_amount(1) == "1"
    end

    test "parses amount string to pesewas" do
      assert MtnMomo.parse_amount("10000") == 10000
      assert MtnMomo.parse_amount("100") == 100
    end
  end
end
