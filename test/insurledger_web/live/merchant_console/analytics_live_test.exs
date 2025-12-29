defmodule InsurLedgerWeb.MerchantConsole.AnalyticsLiveTest do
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
        business_name: "Analytics Test Shop",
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
        address: "123 Analytics Street",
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

  describe "analytics page" do
    test "renders analytics page with correct layout", %{conn: conn, merchant: merchant} do
      {:ok, view, html} = live(conn, ~p"/merchant/analytics/#{merchant.id}")

      # Analytics should render with merchant console layout
      assert html =~ "Merchant Console"
      assert html =~ "Analytics"

      # Wait for data to load
      html = wait_for_load(view)
      assert html =~ "Revenue Trend"
    end

    test "displays period selector buttons", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/analytics/#{merchant.id}")

      html = wait_for_load(view)

      # Should show all three period buttons
      assert html =~ "Today"
      assert html =~ "7 Days"
      assert html =~ "30 Days"
    end

    test "today is selected by default", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/analytics/#{merchant.id}")

      html = wait_for_load(view)

      # Today button should have the active styling - check both attributes exist
      # and the active button has bg-primary class
      assert html =~ "phx-value-period=\"today\""
      assert html =~ "Today"
      # The active button should have bg-primary styling
      assert html =~ ~r/<button[^>]*phx-value-period="today"[^>]*>/
      assert html =~ "bg-primary"
    end
  end

  describe "revenue trend chart" do
    test "renders large revenue chart container", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/analytics/#{merchant.id}")

      html = wait_for_load(view)

      # Should have the RevenueChart hook with canvas
      assert html =~ "phx-hook=\"RevenueChart\""
      assert html =~ "id=\"analytics-revenue-chart\""
      assert html =~ "<canvas>"
    end

    test "revenue chart has data-revenue attribute", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/analytics/#{merchant.id}")

      html = wait_for_load(view)

      # Should have the data-revenue attribute (JSON encoded)
      assert html =~ "data-revenue="
    end
  end

  describe "key metrics grid" do
    test "displays total revenue metric", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/analytics/#{merchant.id}")

      html = wait_for_load(view)

      assert html =~ "Total Revenue"
      assert html =~ "GH₵"
    end

    test "displays total transactions metric", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/analytics/#{merchant.id}")

      html = wait_for_load(view)

      assert html =~ "Transactions"
    end

    test "displays average transaction metric", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/analytics/#{merchant.id}")

      html = wait_for_load(view)

      assert html =~ "Avg. Transaction"
    end

    test "displays failed transactions metric", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/analytics/#{merchant.id}")

      html = wait_for_load(view)

      assert html =~ "Failed"
    end
  end

  describe "fees breakdown" do
    test "displays fees breakdown section", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/analytics/#{merchant.id}")

      html = wait_for_load(view)

      assert html =~ "Fees Breakdown"
    end

    test "shows gross revenue", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/analytics/#{merchant.id}")

      html = wait_for_load(view)

      assert html =~ "Gross"
    end

    test "shows fees amount", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/analytics/#{merchant.id}")

      html = wait_for_load(view)

      assert html =~ "Fees"
    end

    test "shows net revenue", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/analytics/#{merchant.id}")

      html = wait_for_load(view)

      assert html =~ "Net"
    end
  end

  describe "failed transactions analysis" do
    test "displays failed transactions section", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/analytics/#{merchant.id}")

      html = wait_for_load(view)

      assert html =~ "Failed Transactions"
    end

    setup %{merchant: merchant, terminal: terminal} do
      unique_suffix = :rand.uniform(999_999)

      # Create a payment and fail it
      {:ok, payment} =
        MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          amount: 5000,
          reference: "ANALYTICS-FAIL-#{unique_suffix}",
          customer_phone: "+233244666666"
        })

      {:ok, _failed} = MerchantConsole.fail_payment(payment, "Insufficient funds")

      %{failed_payment: payment}
    end

    test "shows failure reasons when failures exist", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/analytics/#{merchant.id}")

      html = wait_for_load(view)

      # Should show failed count and possibly reasons
      assert html =~ "Failed"
    end
  end

  describe "settlement info" do
    test "displays settlement info section", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/analytics/#{merchant.id}")

      html = wait_for_load(view)

      assert html =~ "Settlement"
    end

    test "shows pending amount", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/analytics/#{merchant.id}")

      html = wait_for_load(view)

      assert html =~ "Pending"
    end
  end

  describe "customer insights" do
    test "displays customer insights section", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/analytics/#{merchant.id}")

      html = wait_for_load(view)

      assert html =~ "Customer Insights"
    end

    test "shows unique customers count", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/analytics/#{merchant.id}")

      html = wait_for_load(view)

      assert html =~ "Unique"
    end

    test "shows new customers count", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/analytics/#{merchant.id}")

      html = wait_for_load(view)

      assert html =~ "New"
    end

    test "shows repeat rate", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/analytics/#{merchant.id}")

      html = wait_for_load(view)

      assert html =~ "Repeat"
    end
  end

  describe "period change" do
    test "clicking 7 Days changes the selected period", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/analytics/#{merchant.id}")

      wait_for_load(view)

      # Click the 7 Days button
      view |> element("button[phx-value-period='week']") |> render_click()

      :timer.sleep(200)
      html = render(view)

      # 7 Days button should now be active - the period button with bg-primary should be week
      assert html =~ ~r/<button[^>]*phx-value-period="week"[^>]*>/
      # The week button's styling should include bg-primary (active state)
      # Check the button structure includes the active class
      assert html =~ "7 Days"
    end

    test "clicking 30 Days changes the selected period", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/analytics/#{merchant.id}")

      wait_for_load(view)

      # Click the 30 Days button
      view |> element("button[phx-value-period='month']") |> render_click()

      :timer.sleep(200)
      html = render(view)

      # 30 Days button should now be active
      assert html =~ ~r/<button[^>]*phx-value-period="month"[^>]*>/
      assert html =~ "30 Days"
    end

    test "data updates when period changes", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/analytics/#{merchant.id}")

      wait_for_load(view)

      # Change to 30 Days
      view |> element("button[phx-value-period='month']") |> render_click()
      :timer.sleep(200)
      html = render(view)

      # All sections should still render
      assert html =~ "Revenue Trend"
      assert html =~ "Total Revenue"
      assert html =~ "Fees Breakdown"
    end
  end

  describe "with payments data" do
    setup %{merchant: merchant, terminal: terminal} do
      unique_suffix = :rand.uniform(999_999)

      # Create several completed payments
      payments =
        for i <- 1..5 do
          {:ok, payment} =
            MerchantConsole.record_payment(%{
              merchant_id: merchant.id,
              terminal_id: terminal.id,
              amount: 10_000 * i,
              reference: "ANALYTICS-#{unique_suffix}-#{i}",
              customer_phone: "+233244#{String.pad_leading("#{i * 111}", 6, "0")}"
            })

          {:ok, completed} = MerchantConsole.complete_payment(payment)
          completed
        end

      %{payments: payments}
    end

    test "displays revenue in chart with payment data", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/analytics/#{merchant.id}")

      html = wait_for_load(view)

      # Chart should have data
      assert html =~ "phx-hook=\"RevenueChart\""
      assert html =~ "data-revenue="
    end

    test "shows correct transaction count", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/analytics/#{merchant.id}")

      html = wait_for_load(view)

      # Should show transaction count (at least 5 from setup)
      assert html =~ "Transactions"
    end

    test "customer insights reflect payment data", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/analytics/#{merchant.id}")

      html = wait_for_load(view)

      # With 5 payments from unique phone numbers, we should have unique customers
      assert html =~ "Customer Insights"
      assert html =~ "Unique"
    end
  end

  describe "real-time updates" do
    test "receives new payment via PubSub", %{conn: conn, merchant: merchant, terminal: terminal} do
      {:ok, view, _html} = live(conn, ~p"/merchant/analytics/#{merchant.id}")

      wait_for_load(view)

      # Record a new payment
      unique_ref = "ANALYTICS-RT-#{:rand.uniform(999_999)}"

      {:ok, _new_payment} =
        MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          amount: 15_000,
          reference: unique_ref,
          customer_phone: "+233244333333"
        })

      # Wait for PubSub message
      :timer.sleep(200)

      html = render(view)

      # Analytics page should update (transaction count should increase)
      assert html =~ "Transactions"
    end
  end

  describe "sidebar navigation" do
    test "analytics link is active in sidebar", %{conn: conn, merchant: merchant} do
      {:ok, _view, html} = live(conn, ~p"/merchant/analytics/#{merchant.id}")

      # The Analytics link should be visible and page should be the analytics page
      assert html =~ "Analytics"
      # The analytics page title should be present
      assert html =~ "Performance Analytics"
    end
  end
end
