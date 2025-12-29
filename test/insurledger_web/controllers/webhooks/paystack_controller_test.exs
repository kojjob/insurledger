defmodule InsurLedgerWeb.Webhooks.PaystackControllerTest do
  use InsurLedgerWeb.ConnCase, async: true

  import InsurLedger.InsuranceFixtures

  alias InsurLedger.Insurance.PolicyPayments
  alias InsurLedger.Adapters.Paystack

  @valid_charge_success %{
    "event" => "charge.success",
    "data" => %{
      "id" => 123_456_789,
      "reference" => "test_ref_12345",
      "amount" => 10000,
      "currency" => "GHS",
      "status" => "success",
      "channel" => "mobile_money",
      "gateway_response" => "Successful",
      "paid_at" => "2024-01-15T10:30:00.000Z",
      "customer" => %{
        "email" => "customer@example.com",
        "phone" => "+233244123456"
      },
      "authorization" => %{
        "channel" => "mobile_money"
      },
      "metadata" => %{
        "policy_id" => "test_policy_id"
      }
    }
  }

  @valid_charge_failed %{
    "event" => "charge.failed",
    "data" => %{
      "id" => 123_456_790,
      "reference" => "test_ref_12345",
      "amount" => 10000,
      "currency" => "GHS",
      "status" => "failed",
      "gateway_response" => "Insufficient Funds",
      "metadata" => %{}
    }
  }

  describe "handle/2" do
    setup do
      # Create a policy payment to process
      # Use active fixtures to ensure agent can sell policies
      broker = active_broker_fixture()
      agent = active_agent_fixture(%{broker_id: broker.id})
      insurer = active_insurer_fixture()
      policy = policy_fixture(%{agent_id: agent.id, insurer_id: insurer.id})

      {:ok, payment} =
        PolicyPayments.create_payment(%{
          policy_id: policy.id,
          amount: 10000,
          currency: "GHS",
          paystack_reference: "test_ref_12345",
          split_config: %{},
          agent_commission_amount: 1500,
          broker_commission_amount: 150,
          platform_fee_amount: 200,
          insurer_amount: 8150
        })

      %{payment: payment, policy: policy}
    end

    test "processes charge.success event with valid signature", %{conn: conn, payment: payment} do
      payload = Jason.encode!(@valid_charge_success)
      signature = compute_signature(payload)

      conn =
        conn
        |> put_req_header("content-type", "application/json")
        |> put_req_header("x-paystack-signature", signature)
        |> put_raw_body(payload)
        |> post(~p"/webhooks/paystack", @valid_charge_success)

      assert json_response(conn, 200) == %{"success" => true, "message" => "Webhook received"}

      # Verify payment was updated
      {:ok, updated_payment} = PolicyPayments.get_payment(payment.id)
      assert updated_payment.status == :success
      assert updated_payment.paystack_transaction_id == "123456789"
    end

    test "processes charge.failed event with valid signature", %{conn: conn, payment: payment} do
      payload = Jason.encode!(@valid_charge_failed)
      signature = compute_signature(payload)

      conn =
        conn
        |> put_req_header("content-type", "application/json")
        |> put_req_header("x-paystack-signature", signature)
        |> put_raw_body(payload)
        |> post(~p"/webhooks/paystack", @valid_charge_failed)

      assert json_response(conn, 200) == %{"success" => true, "message" => "Webhook received"}

      # Verify payment was updated
      {:ok, updated_payment} = PolicyPayments.get_payment(payment.id)
      assert updated_payment.status == :failed
      assert updated_payment.status_reason == "Insufficient Funds"
    end

    test "rejects request with missing signature", %{conn: conn} do
      payload = Jason.encode!(@valid_charge_success)

      conn =
        conn
        |> put_req_header("content-type", "application/json")
        |> put_raw_body(payload)
        |> post(~p"/webhooks/paystack", @valid_charge_success)

      assert json_response(conn, 401) == %{
               "success" => false,
               "error" => "Missing signature"
             }
    end

    test "rejects request with invalid signature", %{conn: conn} do
      payload = Jason.encode!(@valid_charge_success)

      conn =
        conn
        |> put_req_header("content-type", "application/json")
        |> put_req_header("x-paystack-signature", "invalid_signature_hash")
        |> put_raw_body(payload)
        |> post(~p"/webhooks/paystack", @valid_charge_success)

      assert json_response(conn, 401) == %{
               "success" => false,
               "error" => "Invalid signature"
             }
    end

    test "handles payment not found gracefully", %{conn: conn} do
      # Create event with non-existent reference
      event = put_in(@valid_charge_success, ["data", "reference"], "non_existent_ref")
      payload = Jason.encode!(event)
      signature = compute_signature(payload)

      conn =
        conn
        |> put_req_header("content-type", "application/json")
        |> put_req_header("x-paystack-signature", signature)
        |> put_raw_body(payload)
        |> post(~p"/webhooks/paystack", event)

      # Should still return 200 to acknowledge receipt
      assert json_response(conn, 200) == %{"success" => true, "message" => "Webhook received"}
    end

    test "handles already processed payment idempotently", %{conn: conn, payment: payment} do
      # First, mark the payment as already successful
      {:ok, _} =
        PolicyPayments.process_payment_success(payment, %{
          "id" => 123_456_789,
          "reference" => payment.paystack_reference,
          "channel" => "mobile_money"
        })

      # Now send the webhook again
      payload = Jason.encode!(@valid_charge_success)
      signature = compute_signature(payload)

      conn =
        conn
        |> put_req_header("content-type", "application/json")
        |> put_req_header("x-paystack-signature", signature)
        |> put_raw_body(payload)
        |> post(~p"/webhooks/paystack", @valid_charge_success)

      # Should return 200 even for duplicate webhooks
      assert json_response(conn, 200) == %{"success" => true, "message" => "Webhook received"}
    end

    test "ignores unhandled event types", %{conn: conn} do
      event = %{
        "event" => "subscription.create",
        "data" => %{"id" => 123}
      }

      payload = Jason.encode!(event)
      signature = compute_signature(payload)

      conn =
        conn
        |> put_req_header("content-type", "application/json")
        |> put_req_header("x-paystack-signature", signature)
        |> put_raw_body(payload)
        |> post(~p"/webhooks/paystack", event)

      assert json_response(conn, 200) == %{"success" => true, "message" => "Webhook received"}
    end

    test "handles transfer.success event", %{conn: conn} do
      event = %{
        "event" => "transfer.success",
        "data" => %{
          "id" => 123_456_789,
          "reference" => "transfer_ref_123",
          "amount" => 5000,
          "status" => "success"
        }
      }

      payload = Jason.encode!(event)
      signature = compute_signature(payload)

      conn =
        conn
        |> put_req_header("content-type", "application/json")
        |> put_req_header("x-paystack-signature", signature)
        |> put_raw_body(payload)
        |> post(~p"/webhooks/paystack", event)

      assert json_response(conn, 200) == %{"success" => true, "message" => "Webhook received"}
    end

    test "handles transfer.failed event", %{conn: conn} do
      event = %{
        "event" => "transfer.failed",
        "data" => %{
          "id" => 123_456_789,
          "reference" => "transfer_ref_123",
          "amount" => 5000,
          "status" => "failed",
          "reason" => "Invalid account"
        }
      }

      payload = Jason.encode!(event)
      signature = compute_signature(payload)

      conn =
        conn
        |> put_req_header("content-type", "application/json")
        |> put_req_header("x-paystack-signature", signature)
        |> put_raw_body(payload)
        |> post(~p"/webhooks/paystack", event)

      assert json_response(conn, 200) == %{"success" => true, "message" => "Webhook received"}
    end
  end

  # Helper to compute valid signature for testing
  defp compute_signature(payload) do
    secret = Application.get_env(:insurledger, :paystack)[:secret_key] || "test_secret_key"

    :crypto.mac(:hmac, :sha512, secret, payload)
    |> Base.encode16(case: :lower)
  end

  # Helper to set raw body in conn assigns (simulating our RawBodyReader plug)
  defp put_raw_body(conn, body) do
    assign(conn, :raw_body, body)
  end
end
