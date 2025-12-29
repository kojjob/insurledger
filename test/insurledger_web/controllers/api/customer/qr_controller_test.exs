defmodule InsurLedgerWeb.Api.Customer.QRControllerTest do
  use InsurLedgerWeb.ConnCase, async: true

  alias InsurLedger.{Accounts, Merchants, QR}

  setup do
    # Create customer user
    {:ok, customer} =
      Accounts.register_user(%{
        phone: "+233244#{:rand.uniform(999_999) |> Integer.to_string() |> String.pad_leading(6, "0")}",
        pin: "1234",
        pin_confirmation: "1234"
      })

    # Create merchant owner
    {:ok, merchant_owner} =
      Accounts.register_user(%{
        phone: "+233244#{:rand.uniform(999_999) |> Integer.to_string() |> String.pad_leading(6, "0")}",
        pin: "5678",
        pin_confirmation: "5678"
      })

    # Create merchant
    {:ok, merchant} =
      Merchants.create_merchant(%{
        business_name: "Test Market",
        business_type: :retail,
        owner_id: merchant_owner.id,
        owner_phone: merchant_owner.phone
      })

    # Verify merchant
    {:ok, merchant} = Merchants.verify_merchant(merchant)

    # Create location
    {:ok, location} =
      Merchants.create_location(merchant, %{
        name: "Main Branch",
        address: "123 Market Street",
        city: "Accra",
        region: "Greater Accra"
      })

    # Create terminal
    {:ok, terminal} =
      Merchants.create_terminal(location, %{
        name: "Counter 1",
        terminal_type: :static_qr
      })

    %{
      customer: customer,
      merchant: merchant,
      location: location,
      terminal: terminal
    }
  end

  describe "POST /api/customer/qr/scan" do
    test "successfully decodes static QR payload", %{conn: conn, customer: customer, terminal: terminal, merchant: merchant} do
      # Generate a static QR payload
      {:ok, qr_data} = QR.generate_static_qr(terminal)

      conn =
        conn
        |> put_req_header("x-user-id", customer.id)
        |> post(~p"/api/customer/qr/scan", %{payload: qr_data.payload})

      assert %{
               "success" => true,
               "data" => %{
                 "type" => "static",
                 "merchant" => %{
                   "id" => merchant_id,
                   "name" => "Test Market",
                   "verified" => true
                 },
                 "terminal" => %{
                   "id" => terminal_id,
                   "name" => "Counter 1"
                 },
                 "requires_amount" => true
               }
             } = json_response(conn, 200)

      assert merchant_id == merchant.id
      assert terminal_id == terminal.id
    end

    test "successfully decodes dynamic QR with amount", %{conn: conn, customer: customer, terminal: terminal, merchant: merchant} do
      # Generate a dynamic QR with amount
      {:ok, qr_data} = QR.generate_dynamic_qr(terminal, 5000)

      conn =
        conn
        |> put_req_header("x-user-id", customer.id)
        |> post(~p"/api/customer/qr/scan", %{payload: qr_data.payload})

      assert %{
               "success" => true,
               "data" => %{
                 "type" => "dynamic",
                 "merchant" => %{
                   "id" => _,
                   "name" => "Test Market"
                 },
                 "amount" => 5000,
                 "formatted_amount" => "GHS 50.00",
                 "reference" => _,
                 "requires_amount" => false
               }
             } = json_response(conn, 200)
    end

    test "returns error for invalid QR payload", %{conn: conn, customer: customer} do
      conn =
        conn
        |> put_req_header("x-user-id", customer.id)
        |> post(~p"/api/customer/qr/scan", %{payload: "invalid-qr-data"})

      assert %{
               "success" => false,
               "error" => %{
                 "code" => "invalid_qr",
                 "message" => _
               }
             } = json_response(conn, 422)
    end

    test "returns error for expired QR", %{conn: conn, customer: customer, terminal: terminal} do
      # Generate a properly signed dynamic QR that is already expired
      # Using expires_in: -1 creates a QR that expired 1 minute ago with valid signature
      {:ok, qr_data} = QR.generate_dynamic_qr(terminal, %{amount: 5000, expires_in: -1})

      conn =
        conn
        |> put_req_header("x-user-id", customer.id)
        |> post(~p"/api/customer/qr/scan", %{payload: qr_data.payload})

      assert %{
               "success" => false,
               "error" => %{
                 "code" => "expired_qr"
               }
             } = json_response(conn, 422)
    end

    test "returns error when not authenticated", %{conn: conn, terminal: terminal} do
      {:ok, qr_data} = QR.generate_static_qr(terminal)

      conn = post(conn, ~p"/api/customer/qr/scan", %{payload: qr_data.payload})

      assert json_response(conn, 401)["error"]["message"] =~ "Unauthorized"
    end
  end
end
