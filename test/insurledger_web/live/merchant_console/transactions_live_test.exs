defmodule InsurLedgerWeb.MerchantConsole.TransactionsLiveTest do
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
    :timer.sleep(150)
    render(view)
  end

  describe "transactions page" do
    test "renders transactions page with layout", %{conn: conn, merchant: merchant} do
      {:ok, view, html} = live(conn, ~p"/merchant/transactions/#{merchant.id}")

      # Should render with merchant console layout
      assert html =~ "Merchant Console"
      assert html =~ "Transactions"
    end

    test "displays page header and description", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/transactions/#{merchant.id}")

      html = wait_for_load(view)

      assert html =~ "Transactions"
      assert html =~ "View and manage all payment transactions"
    end

    test "shows empty state when no transactions", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/transactions/#{merchant.id}")

      html = wait_for_load(view)

      assert html =~ "No transactions found"
    end

    test "displays filter controls", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/transactions/#{merchant.id}")

      html = wait_for_load(view)

      # Status filter dropdown
      assert html =~ "All Status"
      # Search input
      assert html =~ "Search"
    end
  end

  describe "with transactions" do
    setup %{merchant: merchant, terminal: terminal} do
      unique_suffix = :rand.uniform(999_999)

      # Create various payment statuses
      {:ok, pending_payment} =
        MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          amount: 5000,
          reference: "TXN-PEND-#{unique_suffix}",
          customer_phone: "+233244111111"
        })

      {:ok, completed_payment} =
        MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          amount: 7500,
          reference: "TXN-COMP-#{unique_suffix}",
          customer_phone: "+233244222222"
        })

      # Complete the payment
      {:ok, completed_payment} = MerchantConsole.complete_payment(completed_payment)

      {:ok, failed_payment} =
        MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          amount: 3000,
          reference: "TXN-FAIL-#{unique_suffix}",
          customer_phone: "+233244333333"
        })

      # Fail the payment
      {:ok, failed_payment} = MerchantConsole.fail_payment(failed_payment, "Insufficient funds")

      %{
        pending_payment: pending_payment,
        completed_payment: completed_payment,
        failed_payment: failed_payment,
        unique_suffix: unique_suffix
      }
    end

    test "displays transaction list", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/transactions/#{merchant.id}")

      html = wait_for_load(view)

      # Should not show empty state
      refute html =~ "No transactions found"

      # Should show transaction table headers
      assert html =~ "Reference"
      assert html =~ "Amount"
      assert html =~ "Status"
      assert html =~ "Customer"
    end

    test "displays payment amounts in cedis", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/transactions/#{merchant.id}")

      html = wait_for_load(view)

      # 5000 pesewas = GH₵ 50.00
      assert html =~ "50.00"
      # 7500 pesewas = GH₵ 75.00
      assert html =~ "75.00"
      # 3000 pesewas = GH₵ 30.00
      assert html =~ "30.00"
    end

    test "masks customer phone numbers", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/transactions/#{merchant.id}")

      html = wait_for_load(view)

      # Phone should be masked
      assert html =~ "+233244***11"
      assert html =~ "+233244***22"
      assert html =~ "+233244***33"
    end

    test "displays correct status badges", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/transactions/#{merchant.id}")

      html = wait_for_load(view)

      assert html =~ "Pending"
      assert html =~ "Completed"
      assert html =~ "Failed"
    end

    test "displays transaction references", %{
      conn: conn,
      merchant: merchant,
      pending_payment: pending_payment,
      completed_payment: completed_payment
    } do
      {:ok, view, _html} = live(conn, ~p"/merchant/transactions/#{merchant.id}")

      html = wait_for_load(view)

      # Should show payment references
      assert html =~ pending_payment.reference
      assert html =~ completed_payment.reference
    end
  end

  describe "status filtering" do
    setup %{merchant: merchant, terminal: terminal} do
      unique_suffix = :rand.uniform(999_999)

      {:ok, pending} =
        MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          amount: 1000,
          reference: "FILTER-PEND-#{unique_suffix}",
          customer_phone: "+233244444444"
        })

      {:ok, completed} =
        MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          amount: 2000,
          reference: "FILTER-COMP-#{unique_suffix}",
          customer_phone: "+233244555555"
        })

      {:ok, completed} = MerchantConsole.complete_payment(completed)

      %{pending: pending, completed: completed}
    end

    test "filters by pending status", %{conn: conn, merchant: merchant, pending: pending, completed: completed} do
      {:ok, view, _html} = live(conn, ~p"/merchant/transactions/#{merchant.id}")

      wait_for_load(view)

      # Click pending filter
      html = view |> element("button[phx-value-status='pending']") |> render_click()

      # Should show pending payment
      assert html =~ pending.reference
      # Should not show completed payment
      refute html =~ completed.reference
    end

    test "filters by completed status", %{conn: conn, merchant: merchant, pending: pending, completed: completed} do
      {:ok, view, _html} = live(conn, ~p"/merchant/transactions/#{merchant.id}")

      wait_for_load(view)

      # Click completed filter
      html = view |> element("button[phx-value-status='completed']") |> render_click()

      # Should show completed payment
      assert html =~ completed.reference
      # Should not show pending payment
      refute html =~ pending.reference
    end

    test "shows all transactions when filter cleared", %{conn: conn, merchant: merchant, pending: pending, completed: completed} do
      {:ok, view, _html} = live(conn, ~p"/merchant/transactions/#{merchant.id}")

      wait_for_load(view)

      # First filter by pending
      view |> element("button[phx-value-status='pending']") |> render_click()

      # Then clear filter (click all)
      html = view |> element("button[phx-value-status='all']") |> render_click()

      # Should show both payments
      assert html =~ pending.reference
      assert html =~ completed.reference
    end
  end

  describe "search functionality" do
    setup %{merchant: merchant, terminal: terminal} do
      unique_suffix = :rand.uniform(999_999)

      {:ok, payment1} =
        MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          amount: 1500,
          reference: "SEARCH-ABC-#{unique_suffix}",
          customer_phone: "+233244666666"
        })

      {:ok, payment2} =
        MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          amount: 2500,
          reference: "SEARCH-XYZ-#{unique_suffix}",
          customer_phone: "+233244777777"
        })

      %{payment1: payment1, payment2: payment2, unique_suffix: unique_suffix}
    end

    test "searches by reference", %{conn: conn, merchant: merchant, payment1: payment1, payment2: payment2, unique_suffix: unique_suffix} do
      {:ok, view, _html} = live(conn, ~p"/merchant/transactions/#{merchant.id}")

      wait_for_load(view)

      # Search for ABC reference
      html =
        view
        |> form("#search-form", %{search: "ABC"})
        |> render_submit()

      # Should show payment1
      assert html =~ payment1.reference
      # Should not show payment2
      refute html =~ payment2.reference
    end

    test "searches by phone number", %{conn: conn, merchant: merchant, payment1: payment1, payment2: payment2} do
      {:ok, view, _html} = live(conn, ~p"/merchant/transactions/#{merchant.id}")

      wait_for_load(view)

      # Search for phone ending in 666666
      html =
        view
        |> form("#search-form", %{search: "666666"})
        |> render_submit()

      # Should show payment1
      assert html =~ payment1.reference
      # Should not show payment2
      refute html =~ payment2.reference
    end

    test "shows empty state when search has no results", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/transactions/#{merchant.id}")

      wait_for_load(view)

      # Search for something that doesn't exist
      html =
        view
        |> form("#search-form", %{search: "NONEXISTENT123"})
        |> render_submit()

      assert html =~ "No transactions found"
    end

    test "clears search and shows all transactions", %{conn: conn, merchant: merchant, payment1: payment1, payment2: payment2} do
      {:ok, view, _html} = live(conn, ~p"/merchant/transactions/#{merchant.id}")

      wait_for_load(view)

      # First search
      view
      |> form("#search-form", %{search: "ABC"})
      |> render_submit()

      # Clear search
      html =
        view
        |> element("button[phx-click='clear_search']")
        |> render_click()

      # Should show both payments
      assert html =~ payment1.reference
      assert html =~ payment2.reference
    end
  end

  describe "pagination" do
    setup %{merchant: merchant, terminal: terminal} do
      unique_suffix = :rand.uniform(999_999)

      # Create 25 payments for pagination testing
      payments =
        for i <- 1..25 do
          {:ok, payment} =
            MerchantConsole.record_payment(%{
              merchant_id: merchant.id,
              terminal_id: terminal.id,
              amount: 1000 * i,
              reference: "PAGE-#{String.pad_leading("#{i}", 2, "0")}-#{unique_suffix}",
              customer_phone: "+233244#{String.pad_leading("#{i}", 6, "0")}"
            })

          payment
        end

      %{payments: payments, unique_suffix: unique_suffix}
    end

    test "shows pagination controls when needed", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/transactions/#{merchant.id}")

      html = wait_for_load(view)

      # Should show pagination
      assert html =~ "Previous"
      assert html =~ "Next"
    end

    test "displays correct page info", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/transactions/#{merchant.id}")

      html = wait_for_load(view)

      # Should show page info (e.g., "Showing 1-20 of 25")
      assert html =~ "Showing"
      assert html =~ "of 25"
    end

    test "navigates to next page", %{conn: conn, merchant: merchant, payments: payments} do
      {:ok, view, _html} = live(conn, ~p"/merchant/transactions/#{merchant.id}")

      wait_for_load(view)

      # Click next page
      html = view |> element("button[phx-click='next_page']") |> render_click()

      # Should show page 2 content
      # First page has 20 items (most recent), second page has remaining 5
      # The most recent payments are at the top, so page 2 would have older ones
      assert html =~ "Showing"
    end

    test "navigates to previous page", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/transactions/#{merchant.id}")

      wait_for_load(view)

      # Go to page 2 first
      view |> element("button[phx-click='next_page']") |> render_click()

      # Then go back
      html = view |> element("button[phx-click='prev_page']") |> render_click()

      # Should be back on page 1
      assert html =~ "Showing 1"
    end
  end

  describe "real-time updates" do
    test "receives new payment via PubSub", %{conn: conn, merchant: merchant, terminal: terminal} do
      {:ok, view, _html} = live(conn, ~p"/merchant/transactions/#{merchant.id}")

      wait_for_load(view)

      # Record a new payment
      unique_ref = "REALTIME-#{:rand.uniform(999_999)}"

      {:ok, new_payment} =
        MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          amount: 8000,
          reference: unique_ref,
          customer_phone: "+233244888888"
        })

      # Wait for PubSub message
      :timer.sleep(200)

      html = render(view)

      # Should show the new payment
      assert html =~ unique_ref
      assert html =~ "80.00"
    end

    test "payment status update is reflected", %{conn: conn, merchant: merchant, terminal: terminal} do
      # Create a payment first
      unique_ref = "STATUS-#{:rand.uniform(999_999)}"

      {:ok, payment} =
        MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          amount: 5000,
          reference: unique_ref,
          customer_phone: "+233244999999"
        })

      {:ok, view, _html} = live(conn, ~p"/merchant/transactions/#{merchant.id}")

      html = wait_for_load(view)
      assert html =~ "Pending"

      # Complete the payment
      {:ok, _updated} = MerchantConsole.complete_payment(payment)

      # Wait for PubSub message
      :timer.sleep(200)

      html = render(view)
      assert html =~ "Completed"
    end
  end

  describe "transaction details" do
    setup %{merchant: merchant, terminal: terminal} do
      unique_suffix = :rand.uniform(999_999)

      {:ok, payment} =
        MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          amount: 15000,
          reference: "DETAIL-#{unique_suffix}",
          customer_phone: "+233244123456",
          metadata: %{"order_id" => "ORD-001"}
        })

      %{payment: payment}
    end

    test "clicking transaction shows details modal", %{conn: conn, merchant: merchant, payment: payment} do
      {:ok, view, _html} = live(conn, ~p"/merchant/transactions/#{merchant.id}")

      wait_for_load(view)

      # Click on transaction row
      html = view |> element("tr[phx-click='show_details'][phx-value-id='#{payment.id}']") |> render_click()

      # Modal should appear with details
      assert html =~ "Transaction Details"
      assert html =~ payment.reference
      assert html =~ "150.00"
    end

    test "close button dismisses details modal", %{conn: conn, merchant: merchant, payment: payment} do
      {:ok, view, _html} = live(conn, ~p"/merchant/transactions/#{merchant.id}")

      wait_for_load(view)

      # Open modal
      view |> element("tr[phx-click='show_details'][phx-value-id='#{payment.id}']") |> render_click()

      # Close modal (use the text button, not the X icon)
      html = view |> element("button[phx-click='close_details']", "Close") |> render_click()

      # Modal should be closed
      refute html =~ "Transaction Details"
    end
  end
end
