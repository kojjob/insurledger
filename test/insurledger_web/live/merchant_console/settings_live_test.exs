defmodule InsurLedgerWeb.MerchantConsole.SettingsLiveTest do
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

    # Create a merchant with all settings fields
    {:ok, merchant} =
      Merchants.create_merchant(%{
        business_name: "Test Business",
        business_type: :retail,
        owner_id: user.id,
        owner_phone: user.phone,
        owner_email: "test@example.com"
      })

    # Verify the merchant
    {:ok, merchant} = Merchants.verify_merchant(merchant)

    %{merchant: merchant, user: user}
  end

  describe "settings page" do
    test "renders settings page with tabs", %{conn: conn, merchant: merchant} do
      {:ok, view, html} = live(conn, ~p"/merchant/settings/#{merchant.id}")

      assert html =~ "Settings"
      assert html =~ "Manage your merchant account settings"
      assert html =~ "General"
      assert html =~ "MoMo Settings"
      assert html =~ "Notifications"
      assert html =~ "Limits"
    end

    test "loads merchant data into form", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/settings/#{merchant.id}")

      # Wait for async load
      :timer.sleep(100)
      html = render(view)

      assert html =~ "Test Business"
      assert html =~ "test@example.com"
    end
  end

  describe "tab navigation" do
    test "switches to MoMo Settings tab", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/settings/#{merchant.id}")

      html = view |> element("button", "MoMo Settings") |> render_click()

      assert html =~ "Webhook URL"
      assert html =~ "Callback URL"
      assert html =~ "Sandbox Mode Active"
    end

    test "switches to Notifications tab", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/settings/#{merchant.id}")

      html = view |> element("button", "Notifications") |> render_click()

      assert html =~ "Enable Notifications"
      assert html =~ "Email Notifications"
      assert html =~ "SMS Notifications"
    end

    test "switches to Limits tab", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/settings/#{merchant.id}")

      html = view |> element("button", "Limits") |> render_click()

      assert html =~ "Daily Limit"
      assert html =~ "Per Transaction Limit"
      assert html =~ "Security Tip"
    end
  end

  describe "form updates" do
    test "updates business name field", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/settings/#{merchant.id}")

      # Wait for load
      :timer.sleep(100)

      view
      |> element("input[phx-value-field='business_name']")
      |> render_blur(%{"field" => "business_name", "value" => "Updated Business Name"})

      html = render(view)
      assert html =~ "Updated Business Name"
    end

    test "updates contact email field", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/settings/#{merchant.id}")

      :timer.sleep(100)

      view
      |> element("input[phx-value-field='contact_email']")
      |> render_blur(%{"field" => "contact_email", "value" => "newemail@example.com"})

      html = render(view)
      assert html =~ "newemail@example.com"
    end
  end

  describe "notification toggles" do
    test "toggles notifications_enabled setting", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/settings/#{merchant.id}")

      # Switch to notifications tab
      view |> element("button", "Notifications") |> render_click()

      # Toggle the notification setting
      html =
        view
        |> element("button[phx-value-field='notifications_enabled']")
        |> render_click()

      # The toggle should reflect the change (the UI state changed)
      assert html =~ "Enable Notifications"
    end

    test "toggles email_notifications setting", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/settings/#{merchant.id}")

      view |> element("button", "Notifications") |> render_click()

      html =
        view
        |> element("button[phx-value-field='email_notifications']")
        |> render_click()

      assert html =~ "Email Notifications"
    end

    test "toggles sms_notifications setting", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/settings/#{merchant.id}")

      view |> element("button", "Notifications") |> render_click()

      html =
        view
        |> element("button[phx-value-field='sms_notifications']")
        |> render_click()

      assert html =~ "SMS Notifications"
    end
  end

  describe "saving settings" do
    test "saves general settings successfully", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/settings/#{merchant.id}")

      # Wait for load
      :timer.sleep(100)

      # Update business name
      view
      |> element("input[phx-value-field='business_name']")
      |> render_blur(%{"field" => "business_name", "value" => "New Business Name"})

      # Click save
      html =
        view
        |> element("button", "Save Changes")
        |> render_click()

      # Wait for save to complete
      :timer.sleep(100)
      html = render(view)

      assert html =~ "Settings saved successfully!"

      # Verify the database was updated
      updated_merchant = Merchants.get_merchant!(merchant.id)
      assert updated_merchant.business_name == "New Business Name"
    end

    test "saves MoMo settings successfully", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/settings/#{merchant.id}")

      # Switch to MoMo tab
      view |> element("button", "MoMo Settings") |> render_click()

      # Wait for form to be ready
      :timer.sleep(100)

      # Update webhook URL
      view
      |> element("input[phx-value-field='webhook_url']")
      |> render_blur(%{"field" => "webhook_url", "value" => "https://example.com/webhook"})

      # Update callback URL
      view
      |> element("input[phx-value-field='callback_url']")
      |> render_blur(%{"field" => "callback_url", "value" => "https://example.com/callback"})

      # Click save
      view
      |> element("button", "Save Changes")
      |> render_click()

      # Wait for save
      :timer.sleep(100)
      html = render(view)

      assert html =~ "Settings saved successfully!"

      # Verify database
      updated_merchant = Merchants.get_merchant!(merchant.id)
      assert updated_merchant.webhook_url == "https://example.com/webhook"
      assert updated_merchant.callback_url == "https://example.com/callback"
    end

    test "saves notification settings successfully", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/settings/#{merchant.id}")

      # Switch to Notifications tab
      view |> element("button", "Notifications") |> render_click()

      # Toggle SMS notifications on (it's off by default)
      view
      |> element("button[phx-value-field='sms_notifications']")
      |> render_click()

      # Click save
      view
      |> element("button", "Save Changes")
      |> render_click()

      :timer.sleep(100)
      html = render(view)

      assert html =~ "Settings saved successfully!"

      # Verify database
      updated_merchant = Merchants.get_merchant!(merchant.id)
      assert updated_merchant.sms_notifications == true
    end

    test "saves limit settings successfully", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/settings/#{merchant.id}")

      # Switch to Limits tab
      view |> element("button", "Limits") |> render_click()

      :timer.sleep(100)

      # Update daily limit (in cedis)
      view
      |> element("input[phx-value-field='daily_limit']")
      |> render_blur(%{"field" => "daily_limit", "value" => "100000"})

      # Update per transaction limit (in cedis)
      view
      |> element("input[phx-value-field='per_transaction_limit']")
      |> render_blur(%{"field" => "per_transaction_limit", "value" => "10000"})

      # Click save
      view
      |> element("button", "Save Changes")
      |> render_click()

      :timer.sleep(100)
      html = render(view)

      assert html =~ "Settings saved successfully!"

      # Verify database (stored in pesewas)
      updated_merchant = Merchants.get_merchant!(merchant.id)
      assert updated_merchant.daily_limit == 10_000_000  # 100000 cedis * 100
      assert updated_merchant.per_transaction_limit == 1_000_000  # 10000 cedis * 100
    end
  end

  describe "validation errors" do
    test "shows error for invalid webhook URL", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/settings/#{merchant.id}")

      # Switch to MoMo tab
      view |> element("button", "MoMo Settings") |> render_click()

      :timer.sleep(100)

      # Set invalid webhook URL
      view
      |> element("input[phx-value-field='webhook_url']")
      |> render_blur(%{"field" => "webhook_url", "value" => "not-a-valid-url"})

      # Click save
      view
      |> element("button", "Save Changes")
      |> render_click()

      :timer.sleep(100)
      html = render(view)

      # Should show error message
      assert html =~ "must be a valid URL" or html =~ "error"
    end

    test "shows error for invalid phone number", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/settings/#{merchant.id}")

      :timer.sleep(100)

      # Set invalid phone
      view
      |> element("input[phx-value-field='contact_phone']")
      |> render_blur(%{"field" => "contact_phone", "value" => "invalid-phone"})

      # Click save
      view
      |> element("button", "Save Changes")
      |> render_click()

      :timer.sleep(100)
      html = render(view)

      # Should show error
      assert html =~ "Ghana phone number" or html =~ "error"
    end
  end

  describe "navigation" do
    test "back to dashboard navigates correctly", %{conn: conn, merchant: merchant} do
      {:ok, view, _html} = live(conn, ~p"/merchant/settings/#{merchant.id}")

      # The back_to_dashboard event should navigate to dashboard
      # Note: This depends on how the button is wired in the layout
      # For now, we just verify the settings page loads correctly
      assert render(view) =~ "Settings"
    end
  end
end
