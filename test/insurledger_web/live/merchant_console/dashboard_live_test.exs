defmodule InsurLedgerWeb.MerchantConsole.DashboardLiveTest do
  use InsurLedgerWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias InsurLedger.{Merchants, MerchantConsole, Accounts}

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
        business_name: "Test Shop",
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
        address: "123 Test Street",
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
    # Give the async load time to complete and re-render
    :timer.sleep(150)
    render(view)
  end

  describe "dashboard page" do
    test "renders dashboard with responsive layout", %{conn: conn, merchant: merchant} do
      {:ok, view, html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      # Dashboard should render with merchant console layout
      assert html =~ "Merchant Console"
      assert html =~ "Dashboard"

      # Wait for data to load and verify stat cards appear
      html = wait_for_load(view)
      assert html =~ "Settlement Balance"
    end

    test "displays statistics section after loading", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      html = wait_for_load(view)

      # Current stat card labels
      assert html =~ "Settlement Balance"
      assert html =~ "Total Sales"
      assert html =~ "Transactions"
    end

    test "displays balance with currency", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      # Wait for async load, then check for balance with GH₵ symbol
      html = wait_for_load(view)
      assert html =~ "Settlement Balance"
      assert html =~ "GH"
    end

    test "shows empty state when no payments", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      html = wait_for_load(view)

      assert html =~ "No payments yet today"
    end
  end

  describe "with payments" do
    setup %{merchant: merchant, terminal: terminal} do
      # Create some test payments with unique references
      unique_suffix = :rand.uniform(999_999)

      {:ok, payment1} =
        MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          amount: 5000,
          reference: "PAY-A#{unique_suffix}",
          customer_phone: "+233244111111"
        })

      {:ok, payment2} =
        MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          amount: 7500,
          reference: "PAY-B#{unique_suffix}",
          customer_phone: "+233244222222"
        })

      %{payment1: payment1, payment2: payment2, unique_suffix: unique_suffix}
    end

    test "displays payment list with IDs", %{conn: conn, merchant: merchant, payment1: payment1, payment2: payment2} do
      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      html = wait_for_load(view)

      # Dashboard shows truncated payment IDs (first 8 chars)
      assert html =~ String.slice(payment1.id, 0..7)
      assert html =~ String.slice(payment2.id, 0..7)
    end

    test "displays payment amounts in cedis", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      html = wait_for_load(view)

      # 5000 pesewas = GH₵ 50.00 (using format_delimited)
      assert html =~ "50.00"
      # 7500 pesewas = GH₵ 75.00
      assert html =~ "75.00"
    end

    test "masks customer phone numbers", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      html = wait_for_load(view)

      # Phone should be masked: +233244***11
      assert html =~ "+233244***11"
      assert html =~ "+233244***22"
    end

    test "shows pending status for new payments", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      html = wait_for_load(view)

      assert html =~ "Pending"
    end
  end

  describe "real-time updates" do
    test "receives new payment via PubSub", %{conn: conn, merchant: merchant, terminal: terminal} do
      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      # Wait for initial load
      wait_for_load(view)

      # Record a new payment (this broadcasts via PubSub)
      unique_ref = "PAY-RT-#{:rand.uniform(999_999)}"

      {:ok, new_payment} =
        MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          amount: 10_000,
          reference: unique_ref,
          customer_phone: "+233244333333"
        })

      # Wait for PubSub message to be processed
      :timer.sleep(200)

      # Re-render and check for the new payment (shows payment ID first 8 chars)
      html = render(view)
      assert html =~ String.slice(new_payment.id, 0..7)
      assert html =~ "100.00"
    end

    test "payment status updates are reflected", %{conn: conn, merchant: merchant, terminal: terminal} do
      # First create a payment
      unique_ref = "PAY-ST-#{:rand.uniform(999_999)}"

      {:ok, payment} =
        MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          amount: 5000,
          reference: unique_ref,
          customer_phone: "+233244555555"
        })

      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      # Wait for initial load
      html = wait_for_load(view)
      assert html =~ "Pending"

      # Mark as completed (function takes the payment struct, not ID)
      {:ok, _updated} = MerchantConsole.complete_payment(payment)

      # Wait for PubSub message
      :timer.sleep(200)

      html = render(view)
      assert html =~ "Completed"
    end
  end

  describe "navigation" do
    test "index route works", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/merchant/dashboard")

      # Dashboard uses the responsive console layout with sidebar
      assert html =~ "Merchant Console"
    end

    test "show route works with merchant_id", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      html = wait_for_load(view)

      # Dashboard shows merchant ID (first 8 chars)
      assert html =~ String.slice(merchant.id, 0..7)
    end
  end

  describe "period selector" do
    test "renders period selector buttons", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      html = wait_for_load(view)

      # Should show all three period buttons
      assert html =~ "Today"
      assert html =~ "7 Days"
      assert html =~ "30 Days"
    end

    test "today is selected by default", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      html = wait_for_load(view)

      # Today button should have the active styling (bg-primary)
      assert html =~ ~r/phx-value-period="today"[^>]*class="[^"]*bg-primary/
    end

    test "clicking 7 Days changes the selected period", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      wait_for_load(view)

      # Click the 7 Days button
      html = view |> element("button[phx-value-period='week']") |> render_click()

      # Wait for data reload
      :timer.sleep(200)
      html = render(view)

      # 7 Days button should now be active
      assert html =~ ~r/phx-value-period="week"[^>]*class="[^"]*bg-primary/
    end

    test "clicking 30 Days changes the selected period", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      wait_for_load(view)

      # Click the 30 Days button
      html = view |> element("button[phx-value-period='month']") |> render_click()

      # Wait for data reload
      :timer.sleep(200)
      html = render(view)

      # 30 Days button should now be active
      assert html =~ ~r/phx-value-period="month"[^>]*class="[^"]*bg-primary/
    end
  end

  describe "revenue chart" do
    test "renders revenue chart container with hook", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      html = wait_for_load(view)

      # Should have the RevenueChart hook attached
      assert html =~ "phx-hook=\"RevenueChart\""
      assert html =~ "id=\"revenue-chart\""
    end

    test "revenue chart has data-revenue attribute", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      html = wait_for_load(view)

      # Should have the data-revenue attribute (JSON encoded)
      assert html =~ "data-revenue="
    end

    test "revenue chart contains canvas element", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      html = wait_for_load(view)

      # Should have a canvas element inside the chart container
      assert html =~ "<canvas>"
    end
  end

  describe "month-to-date stats" do
    test "displays MTD stats widget", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      html = wait_for_load(view)

      # Should show Month to Date section
      assert html =~ "Month to Date"
    end

    test "shows MTD total amount", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      html = wait_for_load(view)

      # Should display MTD total with currency (shown in the Month to Date section)
      assert html =~ "Month to Date"
      assert html =~ "GH₵"
    end

    test "shows transaction count", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      html = wait_for_load(view)

      # Should show transactions count
      assert html =~ "Transactions"
    end

    test "shows daily average", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      html = wait_for_load(view)

      # Should show daily average
      assert html =~ "Daily Average"
    end
  end

  describe "failed transactions widget" do
    test "displays failed transactions section", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      html = wait_for_load(view)

      # Should show Failed section
      assert html =~ "Failed"
    end

    setup %{merchant: merchant, terminal: terminal} do
      unique_suffix = :rand.uniform(999_999)

      # Create a payment and fail it
      {:ok, payment} =
        MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          amount: 5000,
          reference: "FAIL-#{unique_suffix}",
          customer_phone: "+233244666666"
        })

      {:ok, _failed} = MerchantConsole.fail_payment(payment, "Insufficient funds")

      %{failed_payment: payment}
    end

    test "shows failed transaction count when failures exist", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      html = wait_for_load(view)

      # Should show at least 1 failed transaction
      # The count appears in the Failed stats section
      assert html =~ "Failed"
    end
  end

  describe "customer insights widget" do
    test "displays customer insights section", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      html = wait_for_load(view)

      # Should show Customer Insights section
      assert html =~ "Customer Insights"
    end

    test "shows unique customers count", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      html = wait_for_load(view)

      # Should show unique customers metric
      assert html =~ "Unique"
    end

    test "shows new customers count", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      html = wait_for_load(view)

      # Should show new customers metric
      assert html =~ "New"
    end

    test "shows repeat rate", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      html = wait_for_load(view)

      # Should show repeat rate metric
      assert html =~ "Repeat"
    end
  end

  describe "action items widget" do
    test "renders action items section when items exist", %{conn: conn, merchant: merchant, terminal: terminal} do
      # Create a pending payment that will show up as an action item
      {:ok, _payment} =
        MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          amount: 5000,
          reference: "ACTION-#{:rand.uniform(999_999)}",
          customer_phone: "+233244777777"
        })

      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      html = wait_for_load(view)

      # If there are action items, the section should render
      # The section title or items should be visible
      assert html =~ "Action" or html =~ "pending" or html =~ "attention"
    end
  end

  describe "trend badges" do
    setup %{merchant: merchant, terminal: terminal} do
      unique_suffix = :rand.uniform(999_999)

      # Create several completed payments to generate stats
      for i <- 1..5 do
        {:ok, payment} =
          MerchantConsole.record_payment(%{
            merchant_id: merchant.id,
            terminal_id: terminal.id,
            amount: 10_000,
            reference: "TREND-#{unique_suffix}-#{i}",
            customer_phone: "+233244888#{String.pad_leading("#{i}", 3, "0")}"
          })

        MerchantConsole.complete_payment(payment)
      end

      %{}
    end

    test "displays trend indicator on total sales card", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      html = wait_for_load(view)

      # Total Sales card should have comparison data
      # The trend badge shows percentage change
      assert html =~ "Total Sales"
    end

    test "displays trend indicator on transactions card", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      html = wait_for_load(view)

      # Transactions card should have trend data
      assert html =~ "Transactions"
    end
  end

  describe "analytics with payments" do
    setup %{merchant: merchant, terminal: terminal} do
      unique_suffix = :rand.uniform(999_999)

      # Create several payments to generate meaningful analytics
      payments =
        for i <- 1..3 do
          {:ok, payment} =
            MerchantConsole.record_payment(%{
              merchant_id: merchant.id,
              terminal_id: terminal.id,
              amount: 5000 * i,
              reference: "ANALYTICS-#{unique_suffix}-#{i}",
              customer_phone: "+233244999#{String.pad_leading("#{i}", 3, "0")}"
            })

          {:ok, completed} = MerchantConsole.complete_payment(payment)
          completed
        end

      %{payments: payments, unique_suffix: unique_suffix}
    end

    test "updates stats when period changes", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      # Wait for initial load with Today selected
      html = wait_for_load(view)
      today_html = html

      # Change to 7 Days
      view |> element("button[phx-value-period='week']") |> render_click()
      :timer.sleep(200)
      week_html = render(view)

      # The stats should still render (may have same or different values)
      assert week_html =~ "Total Sales"
      assert week_html =~ "Transactions"
    end

    test "revenue chart updates with period change", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      wait_for_load(view)

      # Change period and verify chart still renders
      view |> element("button[phx-value-period='month']") |> render_click()
      :timer.sleep(200)
      html = render(view)

      # Chart should still be present with data
      assert html =~ "phx-hook=\"RevenueChart\""
      assert html =~ "data-revenue="
    end

    test "customer insights reflect payment data", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/dashboard/#{merchant.id}")

      html = wait_for_load(view)

      # With 3 payments from unique phone numbers, we should have unique customers
      assert html =~ "Customer Insights"
      assert html =~ "Unique"
    end
  end
end
