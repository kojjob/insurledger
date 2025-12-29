defmodule InsurLedger.MerchantConsole.MomoTransferServiceTest do
  use InsurLedger.DataCase, async: true

  alias InsurLedger.MerchantConsole.MomoTransferService
  alias InsurLedger.PaymentRails.MtnMomo.Transaction

  @valid_phone "0241234567"
  @valid_amount 5000
  @merchant_id "test-merchant-123"

  describe "validate_phone/1" do
    test "accepts valid MTN Ghana numbers" do
      # MTN prefixes: 24, 54, 55, 59
      assert {:ok, "+233241234567"} = MomoTransferService.validate_phone("0241234567")
      assert {:ok, "+233541234567"} = MomoTransferService.validate_phone("0541234567")
      assert {:ok, "+233551234567"} = MomoTransferService.validate_phone("0551234567")
      assert {:ok, "+233591234567"} = MomoTransferService.validate_phone("0591234567")
    end

    test "accepts numbers with country code" do
      assert {:ok, "+233241234567"} = MomoTransferService.validate_phone("+233241234567")
      assert {:ok, "+233241234567"} = MomoTransferService.validate_phone("233241234567")
    end

    test "rejects numbers that are too short" do
      assert {:error, "Phone number is too short"} = MomoTransferService.validate_phone("024123")
      assert {:error, "Phone number is too short"} = MomoTransferService.validate_phone("123")
    end

    test "rejects non-MTN Ghana numbers" do
      # Vodafone prefix
      assert {:error, "Not a valid MTN Ghana number"} = MomoTransferService.validate_phone("0201234567")
      # AirtelTigo prefix
      assert {:error, "Not a valid MTN Ghana number"} = MomoTransferService.validate_phone("0261234567")
    end
  end

  describe "initiate_transfer/1 in sandbox mode" do
    setup do
      # Ensure sandbox mode is enabled for tests
      original_value = Application.get_env(:insurledger, :momo_sandbox)
      Application.put_env(:insurledger, :momo_sandbox, true)

      on_exit(fn ->
        if original_value do
          Application.put_env(:insurledger, :momo_sandbox, original_value)
        else
          Application.delete_env(:insurledger, :momo_sandbox)
        end
      end)

      :ok
    end

    test "returns a pending transaction" do
      params = %{
        merchant_id: @merchant_id,
        phone: @valid_phone,
        amount: @valid_amount,
        reference: "TEST-REF-123"
      }

      assert {:ok, %Transaction{} = transaction} = MomoTransferService.initiate_transfer(params)
      assert transaction.status == :pending
      assert transaction.amount == @valid_amount
      assert transaction.type == :disbursement
      assert transaction.currency == "GHS"
      assert transaction.external_id == "TEST-REF-123"
      assert is_binary(transaction.reference_id)
    end

    test "formats phone number in transaction" do
      params = %{
        merchant_id: @merchant_id,
        phone: "0241234567",
        amount: @valid_amount,
        reference: "TEST-REF-456"
      }

      assert {:ok, %Transaction{} = transaction} = MomoTransferService.initiate_transfer(params)
      assert transaction.payee_phone == "+233241234567"
    end
  end

  describe "subscribe/1 and unsubscribe/1" do
    test "can subscribe to merchant transfer updates" do
      assert :ok = MomoTransferService.subscribe(@merchant_id)
    end

    test "can unsubscribe from merchant transfer updates" do
      MomoTransferService.subscribe(@merchant_id)
      assert :ok = MomoTransferService.unsubscribe(@merchant_id)
    end
  end

  describe "PubSub broadcasts" do
    setup do
      # Ensure sandbox mode for predictable behavior
      Application.put_env(:insurledger, :momo_sandbox, true)

      on_exit(fn ->
        Application.delete_env(:insurledger, :momo_sandbox)
      end)

      :ok
    end

    test "broadcasts transfer_initiated when transfer starts" do
      # Use unique merchant ID to avoid message leakage between tests
      merchant_id = "broadcast-test-1-#{System.unique_integer([:positive])}"
      MomoTransferService.subscribe(merchant_id)

      params = %{
        merchant_id: merchant_id,
        phone: @valid_phone,
        amount: @valid_amount,
        reference: "BROADCAST-TEST-1"
      }

      {:ok, _transaction} = MomoTransferService.initiate_transfer(params)

      assert_receive {:transfer_initiated, %Transaction{} = transaction}
      assert transaction.status == :pending
      assert transaction.external_id == "BROADCAST-TEST-1"
    end

    test "broadcasts transfer_completed after sandbox simulation" do
      # Use unique merchant ID to avoid message leakage between tests
      merchant_id = "broadcast-test-2-#{System.unique_integer([:positive])}"
      MomoTransferService.subscribe(merchant_id)

      params = %{
        merchant_id: merchant_id,
        phone: @valid_phone,
        amount: @valid_amount,
        reference: "BROADCAST-TEST-2"
      }

      {:ok, _transaction} = MomoTransferService.initiate_transfer(params)

      # Wait for the async completion (sandbox takes 1-3 seconds)
      assert_receive {:transfer_completed, %Transaction{} = completed_transaction}, 5000
      assert completed_transaction.status in [:successful, :failed]
      assert completed_transaction.external_id == "BROADCAST-TEST-2"

      if completed_transaction.status == :successful do
        assert is_binary(completed_transaction.financial_transaction_id)
        assert completed_transaction.completed_at != nil
      end
    end
  end
end
