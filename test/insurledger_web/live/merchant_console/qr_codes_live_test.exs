defmodule InsurLedgerWeb.MerchantConsole.QRCodesLiveTest do
  use InsurLedgerWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias InsurLedger.{Merchants, Accounts}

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
        business_name: "QR Test Shop",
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

    # Create terminals
    {:ok, terminal1} =
      Merchants.create_terminal(location, %{
        name: "Counter 1",
        terminal_type: :static_qr
      })

    {:ok, terminal2} =
      Merchants.create_terminal(location, %{
        name: "Counter 2",
        terminal_type: :dynamic_qr
      })

    %{merchant: merchant, location: location, terminals: [terminal1, terminal2], user: user}
  end

  # Helper to wait for LiveView to finish loading
  defp wait_for_load(view) do
    :timer.sleep(150)
    render(view)
  end

  describe "QR codes page" do
    test "renders QR codes page with merchant layout", %{conn: conn, merchant: merchant} do
      {:ok, view, html} = live(conn, ~p"/merchant/qr-codes/#{merchant.id}")

      # Should render with merchant console layout
      assert html =~ "Merchant Console"
      assert html =~ "QR Codes"
    end

    test "displays terminals list", %{conn: conn, merchant: merchant, terminals: terminals} do
      {:ok, view, _html} = live(conn, ~p"/merchant/qr-codes/#{merchant.id}")

      html = wait_for_load(view)

      # Should display terminal names
      assert html =~ "Counter 1"
      assert html =~ "Counter 2"
    end

    test "shows terminal types", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/qr-codes/#{merchant.id}")

      html = wait_for_load(view)

      # Should show terminal type badges
      assert html =~ "Static" or html =~ "static"
      assert html =~ "Dynamic" or html =~ "dynamic"
    end

    test "displays terminal IDs", %{conn: conn, merchant: merchant, terminals: [terminal | _]} do
      {:ok, view, _html} = live(conn, ~p"/merchant/qr-codes/#{merchant.id}")

      html = wait_for_load(view)

      # Should show terminal ID (at least first 8 chars)
      assert html =~ String.slice(terminal.terminal_id, 0..7)
    end
  end

  describe "QR code generation" do
    test "can view static QR code for terminal", %{conn: conn, merchant: merchant, terminals: [terminal | _]} do
      {:ok, view, _html} = live(conn, ~p"/merchant/qr-codes/#{merchant.id}")

      wait_for_load(view)

      # Click to view QR code for the terminal
      html = view |> element("[data-terminal-id=\"#{terminal.id}\"] [data-action=\"view-qr\"]") |> render_click()

      # Should show the QR code modal or section
      assert html =~ "QR Code" or html =~ "qr-code"
    end

    test "displays download options", %{conn: conn, merchant: merchant, terminals: [terminal | _]} do
      {:ok, view, _html} = live(conn, ~p"/merchant/qr-codes/#{merchant.id}")

      wait_for_load(view)

      # View QR code
      view |> element("[data-terminal-id=\"#{terminal.id}\"] [data-action=\"view-qr\"]") |> render_click()

      html = render(view)

      # Should show download options
      assert html =~ "Download" or html =~ "download"
    end
  end

  describe "dynamic QR generation" do
    test "shows generate dynamic QR form", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/qr-codes/#{merchant.id}")

      html = wait_for_load(view)

      # Should have a section for generating dynamic QR
      assert html =~ "Dynamic" or html =~ "Generate"
    end

    test "can generate dynamic QR with amount", %{conn: conn, merchant: merchant, terminals: [terminal | _]} do
      {:ok, view, _html} = live(conn, ~p"/merchant/qr-codes/#{merchant.id}")

      wait_for_load(view)

      # Open dynamic QR form for terminal
      view |> element("[data-terminal-id=\"#{terminal.id}\"] [data-action=\"generate-dynamic\"]") |> render_click()

      # Fill in amount
      html =
        view
        |> form("#dynamic-qr-form", %{amount: "50.00"})
        |> render_submit()

      # Should show the generated QR or success
      assert html =~ "QR" or html =~ "Generated" or html =~ "Success"
    end
  end

  describe "location grouping" do
    test "groups terminals by location", %{conn: conn, merchant: merchant, location: location} do
      {:ok, view, _html} = live(conn, ~p"/merchant/qr-codes/#{merchant.id}")

      html = wait_for_load(view)

      # Should show location name as a group header
      assert html =~ location.name
    end
  end

  describe "empty state" do
    test "shows empty state when no terminals", %{conn: conn, user: user} do
      # Create a merchant without terminals
      {:ok, merchant} =
        Merchants.create_merchant(%{
          business_name: "Empty Shop",
          business_type: :retail,
          owner_id: user.id,
          owner_phone: user.phone
        })

      {:ok, merchant} = Merchants.verify_merchant(merchant)

      {:ok, view, _html} = live(conn, ~p"/merchant/qr-codes/#{merchant.id}")

      html = wait_for_load(view)

      # Should show empty state
      assert html =~ "No terminals" or html =~ "no terminal" or html =~ "Create" or html =~ "Add"
    end
  end

  describe "navigation" do
    test "has link to settings for terminal management", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/qr-codes/#{merchant.id}")

      html = wait_for_load(view)

      # Should have a link to settings or terminal management
      assert html =~ "Settings" or html =~ "Manage"
    end
  end
end
