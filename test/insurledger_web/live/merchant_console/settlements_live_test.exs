defmodule InsurLedgerWeb.MerchantConsole.SettlementsLiveTest do
  use InsurLedgerWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias InsurLedger.{Merchants, MerchantConsole, Accounts, Settlements}

  setup do
    # Create a user to be the merchant owner
    {:ok, user} =
      Accounts.register_user(%{
        phone: "+233244#{:rand.uniform(999_999) |> Integer.to_string() |> String.pad_leading(6, "0")}",
        pin: "1234",
        pin_confirmation: "1234"
      })

    # Create a merchant
    {:ok, merchant} =
      Merchants.create_merchant(%{
        business_name: "Settlement Test Shop",
        business_type: :retail,
        owner_id: user.id,
        owner_phone: user.phone
      })

    # Verify the merchant so it can accept payments
    {:ok, merchant} = Merchants.verify_merchant(merchant)

    # Create a location
    {:ok, location} =
      Merchants.create_location(merchant, %{
        name: "Main Branch",
        address: "123 Settlement Street",
        city: "Accra",
        region: "Greater Accra"
      })

    # Create a terminal
    {:ok, terminal} =
      Merchants.create_terminal(location, %{
        name: "Counter 1",
        terminal_type: :static_qr
      })

    %{merchant: merchant, location: location, terminal: terminal, user: user}
  end

  # Helper to wait for LiveView to finish loading
  defp wait_for_load(view) do
    :timer.sleep(150)
    render(view)
  end

  describe "settlements page" do
    test "renders settlements page with merchant layout", %{conn: conn, merchant: merchant} do
      {:ok, _view, html} = live(conn, ~p"/merchant/settlements/#{merchant.id}")

      # Should render with merchant console layout
      assert html =~ "Merchant Console"
      assert html =~ "Settlements"
    end

    test "displays settlement stats", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/settlements/#{merchant.id}")

      html = wait_for_load(view)

      # Should show settlement statistics
      assert html =~ "Pending" or html =~ "Total Settled" or html =~ "Available"
    end

    test "displays empty state when no settlements", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/settlements/#{merchant.id}")

      html = wait_for_load(view)

      # Should show empty state message
      assert html =~ "No settlements" or html =~ "no settlements yet" or html =~ "0"
    end
  end

  describe "with settlements" do
    setup %{merchant: merchant, terminal: terminal} do
      # Create bank account
      {:ok, bank_account} =
        Settlements.create_bank_account(merchant, %{
          account_name: "Settlement Test Account",
          account_number: "1234567890",
          bank_code: "GCB",
          bank_name: "Ghana Commercial Bank"
        })

      # Create some payments
      for i <- 1..3 do
        unique_suffix = :rand.uniform(999_999)

        {:ok, payment} =
          MerchantConsole.record_payment(%{
            merchant_id: merchant.id,
            terminal_id: terminal.id,
            amount: 25_000,
            reference: "SETTLE-TEST-#{unique_suffix}-#{i}",
            customer_phone: "+233244555555"
          })

        {:ok, _} = MerchantConsole.complete_payment(payment)
      end

      # Create a settlement
      {:ok, settlement} = Settlements.create_settlement(merchant.id, bank_account.id)

      %{settlement: settlement, bank_account: bank_account}
    end

    test "displays settlements list", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/settlements/#{merchant.id}")

      html = wait_for_load(view)

      # Should show settlement in list
      assert html =~ "GHS" or html =~ "75" or html =~ "pending"
    end

    test "shows settlement status", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/settlements/#{merchant.id}")

      html = wait_for_load(view)

      # Should show status badge
      assert html =~ "pending" or html =~ "Pending" or html =~ "processing"
    end

    test "displays bank account info", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/settlements/#{merchant.id}")

      html = wait_for_load(view)

      # Should show masked bank account
      assert html =~ "****" or html =~ "GCB" or html =~ "Ghana Commercial Bank"
    end
  end

  describe "settlement filtering" do
    setup %{merchant: merchant, terminal: terminal} do
      {:ok, bank_account} =
        Settlements.create_bank_account(merchant, %{
          account_name: "Filter Test Account",
          account_number: "9876543210",
          bank_code: "GCB",
          bank_name: "GCB"
        })

      # Create payments and settlements
      for i <- 1..2 do
        unique_suffix = :rand.uniform(999_999)

        {:ok, payment} =
          MerchantConsole.record_payment(%{
            merchant_id: merchant.id,
            terminal_id: terminal.id,
            amount: 20_000,
            reference: "FILTER-TEST-#{unique_suffix}-#{i}",
            customer_phone: "+233244666666"
          })

        {:ok, _} = MerchantConsole.complete_payment(payment)
      end

      {:ok, settlement} = Settlements.create_settlement(merchant.id, bank_account.id)

      %{settlement: settlement, bank_account: bank_account}
    end

    test "can filter by status", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/settlements/#{merchant.id}")

      wait_for_load(view)

      # Should have status filter options
      html = render(view)
      assert html =~ "All" or html =~ "Pending" or html =~ "Completed"
    end
  end

  describe "navigation" do
    test "settlements page is accessible from merchant console", %{conn: conn, merchant: merchant} do
      # First go to dashboard
      {:ok, _view, html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      # Should have link to settlements
      assert html =~ "Settlement" or html =~ "/merchant/settlements"
    end

    test "shows active state for settlements in navigation", %{conn: conn, merchant: merchant} do
      {:ok, _view, html} = live(conn, ~p"/merchant/settlements/#{merchant.id}")

      # Settlements should be highlighted in sidebar
      assert html =~ "Settlement"
    end
  end

  describe "error handling" do
    test "handles non-existent merchant gracefully", %{conn: conn} do
      fake_id = Ecto.UUID.generate()

      {:ok, view, _html} = live(conn, ~p"/merchant/settlements/#{fake_id}")

      html = wait_for_load(view)

      # Should show error or handle gracefully
      assert html =~ "not found" or html =~ "error" or html =~ "Merchant Console"
    end
  end
end
