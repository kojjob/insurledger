defmodule InsurLedgerWeb.MerchantConsole.SettingsLive do
  use InsurLedgerWeb, :live_view

  alias InsurLedger.Merchants
  alias InsurLedgerWeb.MerchantLayout

  @impl true
  def mount(_params, session, socket) do
    merchant_id = session["merchant_id"]

    socket =
      socket
      |> assign(:page_title, "Settings")
      |> assign(:merchant_id, merchant_id)
      |> assign(:merchant, nil)
      |> assign(:active_tab, :general)
      |> assign(:loading, true)
      |> assign(:saving, false)
      |> assign(:success_message, nil)
      |> assign(:error_message, nil)
      |> assign(:form, %{
        "business_name" => "",
        "contact_email" => "",
        "contact_phone" => "",
        "webhook_url" => "",
        "callback_url" => "",
        "notifications_enabled" => true,
        "email_notifications" => true,
        "sms_notifications" => false,
        "daily_limit" => "50000",
        "per_transaction_limit" => "5000"
      })

    if connected?(socket) && merchant_id do
      send(self(), :load_data)
    end

    {:ok, socket}
  end

  @impl true
  def handle_params(%{"merchant_id" => merchant_id} = _params, _uri, socket) do
    socket =
      socket
      |> assign(:merchant_id, merchant_id)
      |> assign(:loading, true)

    if connected?(socket) do
      send(self(), :load_data)
    end

    {:noreply, socket}
  end

  def handle_params(_params, _uri, socket) do
    {:noreply, socket}
  end

  @impl true
  def handle_info(:load_data, socket) do
    merchant_id = socket.assigns.merchant_id

    case Merchants.get_merchant(merchant_id) do
      nil ->
        {:noreply, assign(socket, :error, "Merchant not found")}

      merchant ->
        form = %{
          "business_name" => merchant.business_name || "",
          "contact_email" => merchant.owner_email || "",
          "contact_phone" => merchant.owner_phone || "",
          "webhook_url" => merchant.webhook_url || "",
          "callback_url" => merchant.callback_url || "",
          "notifications_enabled" => merchant.notifications_enabled,
          "email_notifications" => merchant.email_notifications,
          "sms_notifications" => merchant.sms_notifications,
          "daily_limit" => format_amount(merchant.daily_limit || 5_000_000),
          "per_transaction_limit" => format_amount(merchant.per_transaction_limit || 500_000)
        }

        socket =
          socket
          |> assign(:merchant, merchant)
          |> assign(:form, form)
          |> assign(:loading, false)

        {:noreply, socket}
    end
  end

  def handle_info(:clear_success, socket) do
    {:noreply, assign(socket, :success_message, nil)}
  end

  @impl true
  def handle_event("switch_tab", %{"tab" => tab}, socket) do
    {:noreply, assign(socket, :active_tab, String.to_existing_atom(tab))}
  end

  def handle_event("update_form", %{"field" => field, "value" => value}, socket) do
    form = Map.put(socket.assigns.form, field, value)
    {:noreply, assign(socket, :form, form)}
  end

  def handle_event("toggle_setting", %{"field" => field}, socket) do
    form = Map.update!(socket.assigns.form, field, &(!&1))
    {:noreply, assign(socket, :form, form)}
  end

  def handle_event("save_settings", _params, socket) do
    socket = assign(socket, :saving, true)

    form = socket.assigns.form
    merchant = socket.assigns.merchant

    # Convert form values to merchant schema format
    attrs = %{
      business_name: form["business_name"],
      owner_email: form["contact_email"],
      owner_phone: form["contact_phone"],
      webhook_url: form["webhook_url"],
      callback_url: form["callback_url"],
      notifications_enabled: form["notifications_enabled"],
      email_notifications: form["email_notifications"],
      sms_notifications: form["sms_notifications"],
      daily_limit: parse_cedis_to_pesewas(form["daily_limit"]),
      per_transaction_limit: parse_cedis_to_pesewas(form["per_transaction_limit"])
    }

    case Merchants.update_merchant_settings(merchant, attrs) do
      {:ok, updated_merchant} ->
        Process.send_after(self(), :clear_success, 3000)

        {:noreply,
         socket
         |> assign(:merchant, updated_merchant)
         |> assign(:saving, false)
         |> assign(:success_message, "Settings saved successfully!")
         |> assign(:error_message, nil)}

      {:error, changeset} ->
        error_message = format_changeset_errors(changeset)

        {:noreply,
         socket
         |> assign(:saving, false)
         |> assign(:error_message, error_message)}
    end
  end

  def handle_event("back_to_dashboard", _params, socket) do
    merchant_id = socket.assigns.merchant_id
    {:noreply, push_navigate(socket, to: ~p"/merchant/dashboard/#{merchant_id}")}
  end

  # Helpers

  defp format_amount(pesewas) when is_integer(pesewas) do
    cedis = div(pesewas, 100)
    Integer.to_string(cedis)
  end
  defp format_amount(_), do: "0"

  defp parse_cedis_to_pesewas(value) when is_binary(value) do
    case Integer.parse(String.trim(value)) do
      {cedis, _} -> cedis * 100  # Convert cedis to pesewas
      :error -> nil
    end
  end
  defp parse_cedis_to_pesewas(_), do: nil

  defp format_changeset_errors(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {msg, opts} ->
      Enum.reduce(opts, msg, fn {key, value}, acc ->
        String.replace(acc, "%{#{key}}", to_string(value))
      end)
    end)
    |> Enum.map(fn {field, errors} ->
      "#{Phoenix.Naming.humanize(field)}: #{Enum.join(errors, ", ")}"
    end)
    |> Enum.join(". ")
  end

  @impl true
  def render(assigns) do
    ~H"""
    <MerchantLayout.console
      merchant={@merchant}
      merchant_id={@merchant_id}
      active_page={:settings}
    >
      <:page_title>Settings</:page_title>
      <:subtitle>Manage your merchant account settings</:subtitle>
      <:actions>
        <%= if @success_message do %>
          <div class="flex items-center gap-2 px-4 py-2 bg-success/10 border border-success/20 rounded-xl">
            <svg class="w-4 h-4 text-success" fill="none" viewBox="0 0 24 24" stroke="currentColor">
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M9 12l2 2 4-4m6 2a9 9 0 11-18 0 9 9 0 0118 0z" />
            </svg>
            <span class="text-sm text-success">{@success_message}</span>
          </div>
        <% end %>
        <%= if @error_message do %>
          <div class="flex items-center gap-2 px-4 py-2 bg-error/10 border border-error/20 rounded-xl">
            <svg class="w-4 h-4 text-error" fill="none" viewBox="0 0 24 24" stroke="currentColor">
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M12 8v4m0 4h.01M21 12a9 9 0 11-18 0 9 9 0 0118 0z" />
            </svg>
            <span class="text-sm text-error">{@error_message}</span>
          </div>
        <% end %>
      </:actions>
      <:content>
      <%!-- Tabs --%>
      <div class="flex items-center gap-3 bg-base-200 rounded-xl p-1.5 overflow-x-auto mb-8">
        <button
          phx-click="switch_tab"
          phx-value-tab="general"
          class={"px-5 py-2.5 text-sm font-medium rounded-lg transition-colors whitespace-nowrap " <> if(@active_tab == :general, do: "bg-primary text-primary-content", else: "text-base-content/60 hover:bg-base-300")}
        >
          General
        </button>
        <button
          phx-click="switch_tab"
          phx-value-tab="momo"
          class={"px-5 py-2.5 text-sm font-medium rounded-lg transition-colors whitespace-nowrap " <> if(@active_tab == :momo, do: "bg-primary text-primary-content", else: "text-base-content/60 hover:bg-base-300")}
        >
          MoMo Settings
        </button>
        <button
          phx-click="switch_tab"
          phx-value-tab="notifications"
          class={"px-5 py-2.5 text-sm font-medium rounded-lg transition-colors whitespace-nowrap " <> if(@active_tab == :notifications, do: "bg-primary text-primary-content", else: "text-base-content/60 hover:bg-base-300")}
        >
          Notifications
        </button>
        <button
          phx-click="switch_tab"
          phx-value-tab="limits"
          class={"px-5 py-2.5 text-sm font-medium rounded-lg transition-colors whitespace-nowrap " <> if(@active_tab == :limits, do: "bg-primary text-primary-content", else: "text-base-content/60 hover:bg-base-300")}
        >
          Limits
        </button>
      </div>

      <%!-- Settings Content --%>
      <%= if @loading do %>
        <div class="bg-base-100 rounded-2xl border border-base-content/10 shadow-sm p-4 sm:p-6 md:p-8">
          <div class="flex flex-col items-center justify-center gap-4">
            <div class="w-8 h-8 border-2 border-primary/30 border-t-primary rounded-full animate-spin"></div>
            <p class="text-base-content/60">Loading settings...</p>
          </div>
        </div>
      <% else %>
        <div class="bg-base-100 rounded-2xl border border-base-content/10 shadow-sm p-4 sm:p-6 md:p-8">
          <%= case @active_tab do %>
            <% :general -> %>
              {render_general_settings(assigns)}
            <% :momo -> %>
              {render_momo_settings(assigns)}
            <% :notifications -> %>
              {render_notification_settings(assigns)}
            <% :limits -> %>
              {render_limit_settings(assigns)}
          <% end %>
        </div>
      <% end %>
      </:content>
    </MerchantLayout.console>
    """
  end

  defp render_general_settings(assigns) do
    ~H"""
    <div class="space-y-8">
      <div>
        <h3 class="text-lg font-semibold text-base-content mb-5">Business Information</h3>
        <div class="grid gap-5 md:grid-cols-2">
          <div>
            <label class="block text-sm font-medium text-base-content/60 mb-2">Business Name</label>
            <input
              type="text"
              value={@form["business_name"]}
              phx-blur="update_form"
              phx-value-field="business_name"
              class="w-full px-4 py-3.5 bg-base-200 border border-base-content/10 rounded-xl text-base-content placeholder-base-content/30 focus:border-primary focus:outline-none focus:ring-1 focus:ring-primary"
              placeholder="Your Business Name"
            />
          </div>
          <div>
            <label class="block text-sm font-medium text-base-content/60 mb-2">Contact Email</label>
            <input
              type="email"
              value={@form["contact_email"]}
              phx-blur="update_form"
              phx-value-field="contact_email"
              class="w-full px-4 py-3.5 bg-base-200 border border-base-content/10 rounded-xl text-base-content placeholder-base-content/30 focus:border-primary focus:outline-none focus:ring-1 focus:ring-primary"
              placeholder="contact@business.com"
            />
          </div>
          <div>
            <label class="block text-sm font-medium text-base-content/60 mb-2">Contact Phone</label>
            <input
              type="tel"
              value={@form["contact_phone"]}
              phx-blur="update_form"
              phx-value-field="contact_phone"
              class="w-full px-4 py-3.5 bg-base-200 border border-base-content/10 rounded-xl text-base-content placeholder-base-content/30 focus:border-primary focus:outline-none focus:ring-1 focus:ring-primary"
              placeholder="+233 XX XXX XXXX"
            />
          </div>
        </div>
      </div>

      <div class="border-t border-base-content/10 pt-8">
        <button
          phx-click="save_settings"
          disabled={@saving}
          class={"px-8 py-3.5 bg-primary hover:bg-primary/90 text-primary-content font-medium rounded-xl transition-colors disabled:opacity-50 disabled:cursor-not-allowed flex items-center gap-2"}
        >
          <%= if @saving do %>
            <div class="w-5 h-5 border-2 border-primary-content/30 border-t-primary-content rounded-full animate-spin"></div>
            <span>Saving...</span>
          <% else %>
            <svg class="w-5 h-5" fill="none" viewBox="0 0 24 24" stroke="currentColor">
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M8 7H5a2 2 0 00-2 2v9a2 2 0 002 2h14a2 2 0 002-2V9a2 2 0 00-2-2h-3m-1 4l-3 3m0 0l-3-3m3 3V4" />
            </svg>
            <span>Save Changes</span>
          <% end %>
        </button>
      </div>
    </div>
    """
  end

  defp render_momo_settings(assigns) do
    ~H"""
    <div class="space-y-8">
      <div>
        <h3 class="text-lg font-semibold text-base-content mb-5">MTN MoMo Integration</h3>
        <div class="grid gap-5">
          <div>
            <label class="block text-sm font-medium text-base-content/60 mb-2">Webhook URL</label>
            <p class="text-xs text-base-content/50 mb-2">Receive transaction notifications at this URL</p>
            <input
              type="url"
              value={@form["webhook_url"]}
              phx-blur="update_form"
              phx-value-field="webhook_url"
              class="w-full px-4 py-3.5 bg-base-200 border border-base-content/10 rounded-xl text-base-content placeholder-base-content/30 focus:border-primary focus:outline-none focus:ring-1 focus:ring-primary font-mono text-sm"
              placeholder="https://your-domain.com/webhooks/momo"
            />
          </div>
          <div>
            <label class="block text-sm font-medium text-base-content/60 mb-2">Callback URL</label>
            <p class="text-xs text-base-content/50 mb-2">Redirect customers after payment completion</p>
            <input
              type="url"
              value={@form["callback_url"]}
              phx-blur="update_form"
              phx-value-field="callback_url"
              class="w-full px-4 py-3.5 bg-base-200 border border-base-content/10 rounded-xl text-base-content placeholder-base-content/30 focus:border-primary focus:outline-none focus:ring-1 focus:ring-primary font-mono text-sm"
              placeholder="https://your-domain.com/payment/complete"
            />
          </div>
        </div>
      </div>

      <div class="bg-warning/10 border border-warning/20 rounded-xl p-5">
        <div class="flex items-start gap-3">
          <svg class="w-5 h-5 text-warning flex-shrink-0 mt-0.5" fill="none" viewBox="0 0 24 24" stroke="currentColor">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M13 16h-1v-4h-1m1-4h.01M21 12a9 9 0 11-18 0 9 9 0 0118 0z" />
          </svg>
          <div>
            <p class="text-sm font-medium text-warning">Sandbox Mode Active</p>
            <p class="text-xs text-base-content/60 mt-1">
              Your integration is running in sandbox mode. Transactions will be simulated and no real money will be moved.
            </p>
          </div>
        </div>
      </div>

      <div class="border-t border-base-content/10 pt-8">
        <button
          phx-click="save_settings"
          disabled={@saving}
          class={"px-8 py-3.5 bg-primary hover:bg-primary/90 text-primary-content font-medium rounded-xl transition-colors disabled:opacity-50 disabled:cursor-not-allowed flex items-center gap-2"}
        >
          <%= if @saving do %>
            <div class="w-5 h-5 border-2 border-primary-content/30 border-t-primary-content rounded-full animate-spin"></div>
            <span>Saving...</span>
          <% else %>
            <svg class="w-5 h-5" fill="none" viewBox="0 0 24 24" stroke="currentColor">
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M8 7H5a2 2 0 00-2 2v9a2 2 0 002 2h14a2 2 0 002-2V9a2 2 0 00-2-2h-3m-1 4l-3 3m0 0l-3-3m3 3V4" />
            </svg>
            <span>Save Changes</span>
          <% end %>
        </button>
      </div>
    </div>
    """
  end

  defp render_notification_settings(assigns) do
    ~H"""
    <div class="space-y-8">
      <div>
        <h3 class="text-lg font-semibold text-base-content mb-5">Notification Preferences</h3>
        <div class="space-y-5">
          <div class="flex items-center justify-between gap-4 p-4 sm:p-5 bg-base-200 rounded-xl">
            <div class="min-w-0 flex-1">
              <p class="font-medium text-base-content">Enable Notifications</p>
              <p class="text-sm text-base-content/50">Receive alerts for important account activity</p>
            </div>
            <button
              phx-click="toggle_setting"
              phx-value-field="notifications_enabled"
              class={"relative w-12 h-6 rounded-full transition-colors flex-shrink-0 " <> if(@form["notifications_enabled"], do: "bg-primary", else: "bg-base-300")}
            >
              <span class={"absolute top-1 w-4 h-4 bg-base-100 rounded-full transition-transform shadow-sm " <> if(@form["notifications_enabled"], do: "left-7", else: "left-1")}></span>
            </button>
          </div>

          <div class="flex items-center justify-between gap-4 p-4 sm:p-5 bg-base-200 rounded-xl">
            <div class="min-w-0 flex-1">
              <p class="font-medium text-base-content">Email Notifications</p>
              <p class="text-sm text-base-content/50">Receive transaction alerts via email</p>
            </div>
            <button
              phx-click="toggle_setting"
              phx-value-field="email_notifications"
              class={"relative w-12 h-6 rounded-full transition-colors flex-shrink-0 " <> if(@form["email_notifications"], do: "bg-primary", else: "bg-base-300")}
            >
              <span class={"absolute top-1 w-4 h-4 bg-base-100 rounded-full transition-transform shadow-sm " <> if(@form["email_notifications"], do: "left-7", else: "left-1")}></span>
            </button>
          </div>

          <div class="flex items-center justify-between gap-4 p-4 sm:p-5 bg-base-200 rounded-xl">
            <div class="min-w-0 flex-1">
              <p class="font-medium text-base-content">SMS Notifications</p>
              <p class="text-sm text-base-content/50">Receive transaction alerts via SMS</p>
            </div>
            <button
              phx-click="toggle_setting"
              phx-value-field="sms_notifications"
              class={"relative w-12 h-6 rounded-full transition-colors flex-shrink-0 " <> if(@form["sms_notifications"], do: "bg-primary", else: "bg-base-300")}
            >
              <span class={"absolute top-1 w-4 h-4 bg-base-100 rounded-full transition-transform shadow-sm " <> if(@form["sms_notifications"], do: "left-7", else: "left-1")}></span>
            </button>
          </div>
        </div>
      </div>

      <div class="border-t border-base-content/10 pt-8">
        <button
          phx-click="save_settings"
          disabled={@saving}
          class={"px-8 py-3.5 bg-primary hover:bg-primary/90 text-primary-content font-medium rounded-xl transition-colors disabled:opacity-50 disabled:cursor-not-allowed flex items-center gap-2"}
        >
          <%= if @saving do %>
            <div class="w-5 h-5 border-2 border-primary-content/30 border-t-primary-content rounded-full animate-spin"></div>
            <span>Saving...</span>
          <% else %>
            <svg class="w-5 h-5" fill="none" viewBox="0 0 24 24" stroke="currentColor">
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M8 7H5a2 2 0 00-2 2v9a2 2 0 002 2h14a2 2 0 002-2V9a2 2 0 00-2-2h-3m-1 4l-3 3m0 0l-3-3m3 3V4" />
            </svg>
            <span>Save Changes</span>
          <% end %>
        </button>
      </div>
    </div>
    """
  end

  defp render_limit_settings(assigns) do
    ~H"""
    <div class="space-y-8">
      <div>
        <h3 class="text-lg font-semibold text-base-content mb-5">Transaction Limits</h3>
        <p class="text-sm text-base-content/50 mb-5">Configure limits to protect your account</p>
        <div class="grid gap-5 md:grid-cols-2">
          <div>
            <label class="block text-sm font-medium text-base-content/60 mb-2">Daily Limit (GHS)</label>
            <div class="relative">
              <span class="absolute left-4 top-1/2 -translate-y-1/2 text-base-content/50 font-medium">GH₵</span>
              <input
                type="text"
                value={@form["daily_limit"]}
                phx-blur="update_form"
                phx-value-field="daily_limit"
                class="w-full pl-14 pr-4 py-3.5 bg-base-200 border border-base-content/10 rounded-xl text-base-content placeholder-base-content/30 focus:border-primary focus:outline-none focus:ring-1 focus:ring-primary font-mono"
                placeholder="50000"
              />
            </div>
            <p class="text-xs text-base-content/50 mt-2">Maximum amount you can transact per day</p>
          </div>
          <div>
            <label class="block text-sm font-medium text-base-content/60 mb-2">Per Transaction Limit (GHS)</label>
            <div class="relative">
              <span class="absolute left-4 top-1/2 -translate-y-1/2 text-base-content/50 font-medium">GH₵</span>
              <input
                type="text"
                value={@form["per_transaction_limit"]}
                phx-blur="update_form"
                phx-value-field="per_transaction_limit"
                class="w-full pl-14 pr-4 py-3.5 bg-base-200 border border-base-content/10 rounded-xl text-base-content placeholder-base-content/30 focus:border-primary focus:outline-none focus:ring-1 focus:ring-primary font-mono"
                placeholder="5000"
              />
            </div>
            <p class="text-xs text-base-content/50 mt-2">Maximum amount per single transaction</p>
          </div>
        </div>
      </div>

      <div class="bg-base-200 rounded-xl p-5">
        <div class="flex items-center gap-3 mb-3">
          <svg class="w-5 h-5 text-primary" fill="none" viewBox="0 0 24 24" stroke="currentColor">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M9 12l2 2 4-4m5.618-4.016A11.955 11.955 0 0112 2.944a11.955 11.955 0 01-8.618 3.04A12.02 12.02 0 003 9c0 5.591 3.824 10.29 9 11.622 5.176-1.332 9-6.03 9-11.622 0-1.042-.133-2.052-.382-3.016z" />
          </svg>
          <p class="font-medium text-base-content">Security Tip</p>
        </div>
        <p class="text-sm text-base-content/60">
          Setting appropriate transaction limits helps protect your account from unauthorized transactions.
          Contact support to request higher limits.
        </p>
      </div>

      <div class="border-t border-base-content/10 pt-8">
        <button
          phx-click="save_settings"
          disabled={@saving}
          class={"px-8 py-3.5 bg-primary hover:bg-primary/90 text-primary-content font-medium rounded-xl transition-colors disabled:opacity-50 disabled:cursor-not-allowed flex items-center gap-2"}
        >
          <%= if @saving do %>
            <div class="w-5 h-5 border-2 border-primary-content/30 border-t-primary-content rounded-full animate-spin"></div>
            <span>Saving...</span>
          <% else %>
            <svg class="w-5 h-5" fill="none" viewBox="0 0 24 24" stroke="currentColor">
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M8 7H5a2 2 0 00-2 2v9a2 2 0 002 2h14a2 2 0 002-2V9a2 2 0 00-2-2h-3m-1 4l-3 3m0 0l-3-3m3 3V4" />
            </svg>
            <span>Save Changes</span>
          <% end %>
        </button>
      </div>
    </div>
    """
  end
end
