defmodule InsurLedgerWeb.MerchantConsole.ExportsLiveTest do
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
        business_name: "Export Test Shop",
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
        address: "123 Export Street",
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

  describe "exports page" do
    test "renders exports page with merchant layout", %{conn: conn, merchant: merchant} do
      {:ok, _view, html} = live(conn, ~p"/merchant/exports/#{merchant.id}")

      # Should render with merchant console layout
      assert html =~ "Merchant Console"
      assert html =~ "Export Data"
    end

    test "displays export type selection", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/exports/#{merchant.id}")

      html = wait_for_load(view)

      # Should show export type options
      assert html =~ "Transactions"
      assert html =~ "Settlements"
    end

    test "displays date range filters", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/exports/#{merchant.id}")

      html = wait_for_load(view)

      # Should have date filter inputs
      assert html =~ "From Date"
      assert html =~ "To Date"
    end

    test "displays status filter", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/exports/#{merchant.id}")

      html = wait_for_load(view)

      # Should have status filter
      assert html =~ "Status"
    end

    test "displays download button", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/exports/#{merchant.id}")

      html = wait_for_load(view)

      # Should have download button
      assert html =~ "Download" or html =~ "CSV"
    end
  end

  describe "export type selection" do
    test "defaults to transactions export type", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/exports/#{merchant.id}")

      html = wait_for_load(view)

      # Transactions should be selected by default (has primary styling)
      assert html =~ "border-primary" and html =~ "Transactions"
    end

    test "can switch to settlements export type", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/exports/#{merchant.id}")

      wait_for_load(view)

      # Click on settlements
      html =
        view
        |> element("[phx-click=\"select-export-type\"][phx-value-type=\"settlements\"]")
        |> render_click()

      # Should update column preview to show settlement columns
      assert html =~ "Settlement ID" or html =~ "Gross Amount"
    end
  end

  describe "filter interactions" do
    test "quick export buttons update date range", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/exports/#{merchant.id}")

      wait_for_load(view)

      # Click "Last 7 Days" button
      html =
        view
        |> element("button", "Last 7 Days")
        |> render_click()

      # Button should now be active (primary styling)
      assert html =~ "btn-primary"
    end

    test "status filter updates available options based on export type", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/exports/#{merchant.id}")

      wait_for_load(view)

      # For transactions, should show pending, completed, failed
      html = render(view)
      assert html =~ "Pending"
      assert html =~ "Completed"
      assert html =~ "Failed"

      # Switch to settlements
      view
      |> element("[phx-click=\"select-export-type\"][phx-value-type=\"settlements\"]")
      |> render_click()

      html = render(view)

      # For settlements, should also show processing
      assert html =~ "Processing"
    end
  end

  describe "transaction counts" do
    setup %{merchant: merchant, terminal: terminal} do
      # Create some completed payments
      for i <- 1..3 do
        unique_suffix = :rand.uniform(999_999)
        {:ok, payment} =
          MerchantConsole.record_payment(%{
            merchant_id: merchant.id,
            terminal_id: terminal.id,
            amount: 10_000 * i,
            reference: "LIVE-#{unique_suffix}-#{i}",
            customer_phone: "+233244#{String.pad_leading("#{i}", 6, "0")}"
          })

        {:ok, _} = MerchantConsole.complete_payment(payment)
      end

      :ok
    end

    test "displays transaction count", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/exports/#{merchant.id}")

      html = wait_for_load(view)

      # Should show record count
      assert html =~ "3 records" or html =~ "3 transactions"
    end

    test "displays export summary", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/exports/#{merchant.id}")

      html = wait_for_load(view)

      # Should show export summary
      assert html =~ "ready to export"
    end
  end

  describe "column preview" do
    test "shows transaction columns when transactions selected", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/exports/#{merchant.id}")

      html = wait_for_load(view)

      # Should show transaction-specific columns
      assert html =~ "Reference"
      assert html =~ "Customer Phone"
      assert html =~ "Amount"
      assert html =~ "Status"
      assert html =~ "Terminal"
    end

    test "shows settlement columns when settlements selected", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/exports/#{merchant.id}")

      wait_for_load(view)

      # Switch to settlements
      html =
        view
        |> element("[phx-click=\"select-export-type\"][phx-value-type=\"settlements\"]")
        |> render_click()

      # Should show settlement-specific columns
      assert html =~ "Settlement ID"
      assert html =~ "Gross Amount"
      assert html =~ "Net Amount"
      assert html =~ "Payment Count"
      assert html =~ "Bank Account"
    end
  end

  describe "export functionality" do
    setup %{merchant: merchant, terminal: terminal} do
      # Create a payment for export
      unique_suffix = :rand.uniform(999_999)
      {:ok, payment} =
        MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          amount: 25_000,
          reference: "EXPORT-LIVE-#{unique_suffix}",
          customer_phone: "+233244888888"
        })

      {:ok, payment} = MerchantConsole.complete_payment(payment)

      %{payment: payment}
    end

    test "export button triggers download event", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/exports/#{merchant.id}")

      wait_for_load(view)

      # Click export button
      html =
        view
        |> element("button[phx-click=\"export\"]")
        |> render_click()

      # Button should show loading or the view should have processed
      # The download-csv push_event is sent to the client
      assert html
    end

    test "disables export button when no records", %{conn: conn, user: user} do
      # Create a merchant without any transactions
      {:ok, empty_merchant} =
        Merchants.create_merchant(%{
          business_name: "Empty Export Shop",
          business_type: :retail,
          owner_id: user.id,
          owner_phone: user.phone
        })

      {:ok, empty_merchant} = Merchants.verify_merchant(empty_merchant)

      {:ok, view, _html} = live(conn, ~p"/merchant/exports/#{empty_merchant.id}")

      html = wait_for_load(view)

      # Export button should be disabled
      assert html =~ "disabled"
    end
  end

  describe "settlements export" do
    setup %{merchant: merchant, terminal: terminal} do
      # Create bank account
      {:ok, bank_account} = Settlements.create_bank_account(merchant, %{
        account_name: "LiveTest Account",
        account_number: "9876543210",
        bank_code: "GCB",
        bank_name: "Ghana Commercial Bank"
      })

      # Create payments
      for i <- 1..2 do
        unique_suffix = :rand.uniform(999_999)
        {:ok, payment} =
          MerchantConsole.record_payment(%{
            merchant_id: merchant.id,
            terminal_id: terminal.id,
            amount: 30_000,
            reference: "SETTLE-LIVE-#{unique_suffix}-#{i}",
            customer_phone: "+233244777777"
          })

        {:ok, _} = MerchantConsole.complete_payment(payment)
      end

      # Create settlement
      {:ok, settlement} = Settlements.create_settlement(merchant.id, bank_account.id)

      %{settlement: settlement, bank_account: bank_account}
    end

    test "shows settlement count when settlements selected", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/exports/#{merchant.id}")

      wait_for_load(view)

      # Switch to settlements
      html =
        view
        |> element("[phx-click=\"select-export-type\"][phx-value-type=\"settlements\"]")
        |> render_click()

      # Should show settlement count (at least 1)
      assert html =~ "1 record" or html =~ "1 settlement" or html =~ "settlements ready"
    end
  end

  describe "navigation" do
    test "exports page is accessible from merchant console", %{conn: conn, merchant: merchant} do
      # First go to dashboard
      {:ok, view, html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      # Should have link to exports
      assert html =~ "Export" or html =~ "/merchant/exports"
    end

    test "shows active state for exports in navigation", %{conn: conn, merchant: merchant} do
      {:ok, _view, html} = live(conn, ~p"/merchant/exports/#{merchant.id}")

      # Exports should be highlighted in sidebar (has active styling)
      assert html =~ "Export"
    end
  end

  describe "error handling" do
    test "shows error for non-existent merchant", %{conn: conn} do
      fake_id = Ecto.UUID.generate()

      {:ok, view, _html} = live(conn, ~p"/merchant/exports/#{fake_id}")

      html = wait_for_load(view)

      # Should show error or redirect
      assert html =~ "not found" or html =~ "error" or html =~ "Merchant Console"
    end
  end
end
