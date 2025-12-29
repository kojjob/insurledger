defmodule InsurLedgerWeb.Api.Customer.BalanceControllerTest do
  use InsurLedgerWeb.ConnCase, async: true

  alias InsurLedger.{Accounts, Ledger}

  setup do
    {:ok, user} =
      Accounts.register_user(%{
        phone: "+233244#{:rand.uniform(999_999) |> Integer.to_string() |> String.pad_leading(6, "0")}",
        pin: "1234",
        pin_confirmation: "1234"
      })

    %{user: user}
  end

  describe "GET /api/customer/balance" do
    test "returns current balance", %{conn: conn, user: user} do
      # Fund account
      {:ok, _} = Ledger.credit_account(user.id, 50_000, "Initial funding")

      conn =
        conn
        |> put_req_header("x-user-id", user.id)
        |> get(~p"/api/customer/balance")

      assert %{
               "success" => true,
               "data" => %{
                 "balance" => 50_000,
                 "formatted_balance" => "GHS 500.00",
                 "currency" => "GHS"
               }
             } = json_response(conn, 200)
    end

    test "returns zero balance for new user", %{conn: conn, user: user} do
      conn =
        conn
        |> put_req_header("x-user-id", user.id)
        |> get(~p"/api/customer/balance")

      assert %{
               "success" => true,
               "data" => %{
                 "balance" => 0,
                 "formatted_balance" => "GHS 0.00"
               }
             } = json_response(conn, 200)
    end

    test "returns error when not authenticated", %{conn: conn} do
      conn = get(conn, ~p"/api/customer/balance")

      assert json_response(conn, 401)["error"]["message"] =~ "Unauthorized"
    end
  end

  describe "GET /api/customer/balance/history" do
    test "returns transaction history", %{conn: conn, user: user} do
      # Create some transactions
      {:ok, _} = Ledger.credit_account(user.id, 100_000, "Initial deposit")
      {:ok, _} = Ledger.debit_account(user.id, 25_000, "Payment to merchant")
      {:ok, _} = Ledger.credit_account(user.id, 10_000, "Refund")

      conn =
        conn
        |> put_req_header("x-user-id", user.id)
        |> get(~p"/api/customer/balance/history")

      assert %{
               "success" => true,
               "data" => transactions
             } = json_response(conn, 200)

      assert length(transactions) == 3

      # Find transactions by description (avoid relying on timestamp ordering)
      refund = Enum.find(transactions, &(&1["description"] == "Refund"))
      payment = Enum.find(transactions, &(&1["description"] == "Payment to merchant"))
      deposit = Enum.find(transactions, &(&1["description"] == "Initial deposit"))

      assert refund["type"] == "credit"
      assert refund["amount"] == 10_000

      assert payment["type"] == "debit"
      assert payment["amount"] == 25_000

      assert deposit["type"] == "credit"
      assert deposit["amount"] == 100_000
    end

    test "supports pagination", %{conn: conn, user: user} do
      # Create 5 transactions
      for i <- 1..5 do
        {:ok, _} = Ledger.credit_account(user.id, i * 1000, "Transaction #{i}")
      end

      conn =
        conn
        |> put_req_header("x-user-id", user.id)
        |> get(~p"/api/customer/balance/history", %{limit: 2, offset: 0})

      assert %{
               "data" => transactions,
               "pagination" => %{
                 "limit" => 2,
                 "offset" => 0,
                 "total" => 5
               }
             } = json_response(conn, 200)

      assert length(transactions) == 2
    end

    test "supports date filtering", %{conn: conn, user: user} do
      {:ok, _} = Ledger.credit_account(user.id, 50_000, "Test deposit")

      today = Date.utc_today()
      start_date = Date.to_iso8601(today)
      end_date = Date.to_iso8601(Date.add(today, 1))

      conn =
        conn
        |> put_req_header("x-user-id", user.id)
        |> get(~p"/api/customer/balance/history", %{start_date: start_date, end_date: end_date})

      assert %{
               "success" => true,
               "data" => transactions
             } = json_response(conn, 200)

      assert length(transactions) >= 1
    end
  end
end
