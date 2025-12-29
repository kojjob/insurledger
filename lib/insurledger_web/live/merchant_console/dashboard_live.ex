defmodule InsurLedgerWeb.MerchantConsole.DashboardLive do
  use InsurLedgerWeb, :live_view

  alias InsurLedger.{MerchantConsole, Merchants}
  alias InsurLedgerWeb.MerchantLayout

  @periods [:today, :week, :month]

  @impl true
  def mount(_params, session, socket) do
    merchant_id = session["merchant_id"]

    socket =
      socket
      |> assign(:page_title, "Merchant Dashboard")
      |> assign(:merchant_id, merchant_id)
      |> assign(:merchant, nil)
      |> assign(:merchants, [])
      |> assign(:selected_period, :today)
      |> assign(:stats, %{total_today: 0, transaction_count_today: 0, average_transaction: 0})
      |> assign(:comparison_stats, nil)
      |> assign(:daily_revenue, [])
      |> assign(:failed_stats, %{count: 0, total: 0, reasons: %{}})
      |> assign(:mtd_stats, %{mtd_total: 0, mtd_count: 0, daily_average: 0})
      |> assign(:action_items, [])
      |> assign(:customer_insights, %{unique_customers: 0, new_customers: 0, repeat_rate: 0.0, top_customers: []})
      |> assign(:fees_breakdown, %{gross: 0, fees: 0, net: 0, fee_percentage: 0.0})
      |> assign(:settlement_info, %{last_settlement: nil, next_settlement: nil, pending_amount: 0, status: :none})
      |> assign(:payments, [])
      |> assign(:balance, 0)
      |> assign(:loading, true)

    if connected?(socket) do
      if merchant_id do
        MerchantConsole.subscribe(merchant_id)
        send(self(), :load_data)
      else
        send(self(), :load_merchants)
      end
    end

    {:ok, socket}
  end

  @impl true
  def handle_params(%{"merchant_id" => merchant_id}, _uri, socket) do
    socket =
      socket
      |> assign(:merchant_id, merchant_id)
      |> assign(:loading, true)

    if connected?(socket) do
      MerchantConsole.subscribe(merchant_id)
      send(self(), :load_data)
    end

    {:noreply, socket}
  end

  def handle_params(_params, _uri, socket) do
    {:noreply, socket}
  end

  @impl true
  def handle_event("change_period", %{"period" => period_str}, socket) do
    period = String.to_existing_atom(period_str)

    if period in @periods do
      socket =
        socket
        |> assign(:selected_period, period)
        |> assign(:loading, true)

      send(self(), :load_data)
      {:noreply, socket}
    else
      {:noreply, socket}
    end
  end

  def handle_event("select_merchant", %{"merchant_id" => merchant_id}, socket) do
    {:noreply, push_navigate(socket, to: ~p"/merchant/dashboard/#{merchant_id}")}
  end

  @impl true
  def handle_info(:load_data, socket) do
    merchant_id = socket.assigns.merchant_id
    period = socket.assigns.selected_period

    case Merchants.get_merchant(merchant_id) do
      nil ->
        {:noreply, assign(socket, :error, "Merchant not found")}

      merchant ->
        # Load all analytics data
        stats = MerchantConsole.get_merchant_stats(merchant_id)
        comparison_stats = MerchantConsole.get_comparison_stats(merchant_id, period)
        daily_revenue = MerchantConsole.get_daily_revenue(merchant_id, days: 7)
        failed_stats = MerchantConsole.get_failed_transaction_stats(merchant_id, period)
        mtd_stats = MerchantConsole.get_mtd_stats(merchant_id)
        action_items = MerchantConsole.get_action_items(merchant_id)
        customer_insights = MerchantConsole.get_customer_insights(merchant_id, period)
        fees_breakdown = MerchantConsole.get_fees_breakdown(merchant_id, period)
        settlement_info = MerchantConsole.get_settlement_info(merchant_id)
        payments = MerchantConsole.list_recent_payments(merchant_id, limit: 10)

        balance = case MerchantConsole.get_merchant_balance(merchant_id) do
          {:ok, b} -> b
          _ -> 0
        end

        socket =
          socket
          |> assign(:merchant, merchant)
          |> assign(:stats, stats)
          |> assign(:comparison_stats, comparison_stats)
          |> assign(:daily_revenue, daily_revenue)
          |> assign(:failed_stats, failed_stats)
          |> assign(:mtd_stats, mtd_stats)
          |> assign(:action_items, action_items)
          |> assign(:customer_insights, customer_insights)
          |> assign(:fees_breakdown, fees_breakdown)
          |> assign(:settlement_info, settlement_info)
          |> assign(:payments, payments)
          |> assign(:balance, balance)
          |> assign(:loading, false)

        {:noreply, socket}
    end
  end

  @impl true
  def handle_info({:new_payment, payment}, socket) do
    payments = [payment | Enum.take(socket.assigns.payments, 9)]
    stats = MerchantConsole.get_merchant_stats(socket.assigns.merchant_id)

    balance = case MerchantConsole.get_merchant_balance(socket.assigns.merchant_id) do
      {:ok, b} -> b
      _ -> 0
    end

    {:noreply,
     socket
     |> assign(:payments, payments)
     |> assign(:stats, stats)
     |> assign(:balance, balance)}
  end

  def handle_info({:payment_updated, payment}, socket) do
    payments =
      Enum.map(socket.assigns.payments, fn p ->
        if p.id == payment.id, do: payment, else: p
      end)

    stats = MerchantConsole.get_merchant_stats(socket.assigns.merchant_id)

    {:noreply,
     socket
     |> assign(:payments, payments)
     |> assign(:stats, stats)}
  end

  def handle_info(:load_merchants, socket) do
    merchants = Merchants.list_merchants(limit: 50)
    {:noreply, assign(socket, :merchants, merchants) |> assign(:loading, false)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <MerchantLayout.console
      merchant={@merchant}
      merchant_id={@merchant_id}
      active_page={:dashboard}
      balance={@balance}
    >
      <:page_title>Merchant Dashboard</:page_title>
      <:subtitle :if={@merchant}>{@merchant.business_name}</:subtitle>

      <:content>
        <%= if @merchant_id == nil do %>
          <%!-- Merchant Selector --%>
          <div class="max-w-2xl mx-auto py-12 animate-reveal">
            <div class="text-center mb-8">
              <div class="w-20 h-20 mx-auto mb-6 rounded-2xl bg-primary/10 flex items-center justify-center">
                <svg class="w-10 h-10 text-primary" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                  <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M19 21V5a2 2 0 00-2-2H7a2 2 0 00-2 2v16m14 0h2m-2 0h-5m-9 0H3m2 0h5M9 7h1m-1 4h1m4-4h1m-1 4h1m-5 10v-5a1 1 0 011-1h2a1 1 0 011 1v5m-4 0h4" />
                </svg>
              </div>
              <h2 class="text-2xl font-bold text-base-content mb-2">Select a Merchant</h2>
              <p class="text-base-content/60">Choose a merchant to view their dashboard and analytics</p>
            </div>

            <%= if @loading do %>
              <div class="flex justify-center py-12">
                <div class="loading loading-spinner loading-lg text-primary"></div>
              </div>
            <% else %>
              <%= if @merchants == [] do %>
                <div class="bento-card p-8 text-center">
                  <div class="w-16 h-16 mx-auto mb-4 rounded-2xl bg-warning/10 flex items-center justify-center">
                    <svg class="w-8 h-8 text-warning" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                      <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M12 9v2m0 4h.01m-6.938 4h13.856c1.54 0 2.502-1.667 1.732-3L13.732 4c-.77-1.333-2.694-1.333-3.464 0L3.34 16c-.77 1.333.192 3 1.732 3z" />
                    </svg>
                  </div>
                  <h3 class="text-lg font-semibold text-base-content mb-2">No Merchants Found</h3>
                  <p class="text-base-content/60 mb-6">Run the seed script to create test data:</p>
                  <code class="block bg-base-200 rounded-lg px-4 py-3 text-sm font-mono text-base-content">
                    mix run priv/repo/seeds.exs
                  </code>
                </div>
              <% else %>
                <div class="grid gap-4">
                  <button
                    :for={merchant <- @merchants}
                    phx-click="select_merchant"
                    phx-value-merchant_id={merchant.id}
                    class="bento-card p-6 text-left hover:bg-primary/5 hover:border-primary/30 transition-all group tap-scale"
                  >
                    <div class="flex items-center justify-between">
                      <div class="flex items-center gap-4">
                        <div class="w-14 h-14 rounded-xl bg-primary/15 flex items-center justify-center group-hover:bg-primary/25 transition-colors">
                          <svg class="w-7 h-7 text-primary" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M19 21V5a2 2 0 00-2-2H7a2 2 0 00-2 2v16m14 0h2m-2 0h-5m-9 0H3m2 0h5M9 7h1m-1 4h1m4-4h1m-1 4h1m-5 10v-5a1 1 0 011-1h2a1 1 0 011 1v5m-4 0h4" />
                          </svg>
                        </div>
                        <div>
                          <h3 class="font-semibold text-lg text-base-content group-hover:text-primary transition-colors">
                            {merchant.business_name}
                          </h3>
                          <p class="text-sm text-base-content/50">
                            Code: {merchant.merchant_code} • {String.capitalize(to_string(merchant.business_type))}
                          </p>
                        </div>
                      </div>
                      <div class="flex items-center gap-3">
                        <span class={if merchant.status == :active, do: "px-3 py-1 rounded-full text-xs font-medium bg-success/10 text-success", else: "px-3 py-1 rounded-full text-xs font-medium bg-warning/10 text-warning"}>
                          {String.capitalize(to_string(merchant.status))}
                        </span>
                        <svg class="w-5 h-5 text-base-content/30 group-hover:text-primary group-hover:translate-x-1 transition-all" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                          <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M9 5l7 7-7 7" />
                        </svg>
                      </div>
                    </div>
                  </button>
                </div>
              <% end %>
            <% end %>
          </div>
        <% else %>
        <div class="space-y-6">
          <%!-- Period Selector --%>
          <div class="flex items-center justify-between animate-reveal">
            <h2 class="text-xl font-bold text-base-content">Overview</h2>
            <div class="flex items-center gap-1 glass-card px-1.5 py-1.5 rounded-xl">
              <button
                :for={period <- [:today, :week, :month]}
                phx-click="change_period"
                phx-value-period={period}
                class={"px-4 py-2 text-sm font-medium rounded-lg transition-all tap-scale " <>
                  if(@selected_period == period,
                    do: "bg-primary text-primary-content shadow-md fintech-glow-purple",
                    else: "text-base-content/70 hover:text-base-content hover:bg-base-content/5"
                  )}
              >
                {period_label(period)}
              </button>
            </div>
          </div>

          <div class="grid grid-cols-12 gap-6">
            <%!-- Left Column: Stats Cards --%>
            <div class="col-span-12 lg:col-span-8">
              <%!-- 2x2 Stats Grid --%>
              <div class="grid grid-cols-1 sm:grid-cols-2 gap-5 mb-6">

                <%!-- Balance Card --%>
                <div class="bento-card p-6 animate-reveal animate-delay-100 hover-lift">
                  <div class="flex items-center justify-between mb-5">
                    <div class="w-12 h-12 rounded-xl bg-primary/15 flex items-center justify-center fintech-glow-purple">
                      <svg class="w-7 h-7 text-primary" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                        <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M3 10h18M7 15h1m4 0h1m-7 4h12a3 3 0 003-3V8a3 3 0 00-3-3H6a3 3 0 00-3 3v8a3 3 0 003 3z" />
                      </svg>
                    </div>
                    <span class="text-sm font-medium text-base-content/50">Settlement Balance</span>
                  </div>
                  <p class="text-3xl font-bold text-base-content">
                    GH₵ {format_delimited(@balance)}
                  </p>
                  <div class="flex items-center gap-2 mt-3">
                    <span class="text-sm text-base-content/50">Available for withdrawal</span>
                  </div>
                </div>

                <%!-- Total Sales Card with Chart --%>
                <div class="bento-card p-6 animate-reveal animate-delay-200 hover-lift">
                  <div class="flex items-center justify-between mb-3">
                    <div class="w-12 h-12 rounded-xl bg-success/15 flex items-center justify-center fintech-glow-green">
                      <svg class="w-7 h-7 text-success" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                        <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M12 8c-1.657 0-3 .895-3 2s1.343 2 3 2 3 .895 3 2-1.343 2-3 2m0-8c1.11 0 2.08.402 2.599 1M12 8V7m0 1v8m0 0v1m0-1c-1.11 0-2.08-.402-2.599-1M21 12a9 9 0 11-18 0 9 9 0 0118 0z" />
                      </svg>
                    </div>
                    <span class="text-sm font-medium text-base-content/50">Total Sales</span>
                  </div>
                  <p class="text-3xl font-bold text-base-content">
                    GH₵ {format_delimited(@stats.total_today)}
                  </p>
                  <div class="flex items-center gap-2 mt-2">
                    {render_trend_badge(assigns)}
                  </div>
                  <%!-- Revenue Sparkline Chart --%>
                  <div
                    id="revenue-chart"
                    phx-hook="RevenueChart"
                    data-revenue={Jason.encode!(@daily_revenue)}
                    class="h-16 mt-3"
                  >
                    <canvas></canvas>
                  </div>
                </div>

                <%!-- Transactions Card --%>
                <div class="bento-card p-6 animate-reveal animate-delay-300 hover-lift">
                  <div class="flex items-center justify-between mb-5">
                    <div class="w-12 h-12 rounded-xl bg-info/15 flex items-center justify-center">
                      <svg class="w-7 h-7 text-info" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                        <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M9 5H7a2 2 0 00-2 2v12a2 2 0 002 2h10a2 2 0 002-2V7a2 2 0 00-2-2h-2M9 5a2 2 0 002 2h2a2 2 0 002-2M9 5a2 2 0 012-2h2a2 2 0 012 2m-6 9l2 2 4-4" />
                      </svg>
                    </div>
                    <span class="text-sm font-medium text-base-content/50">Transactions</span>
                  </div>
                  <p class="text-3xl font-bold text-base-content">
                    {@stats.transaction_count_today}
                  </p>
                  <div class="flex items-center gap-2 mt-3">
                    <span class="text-sm text-base-content/50">Total transactions {period_label(@selected_period)}</span>
                  </div>
                </div>

                <%!-- Failed Transactions Card --%>
                <div class="bento-card p-6 animate-reveal animate-delay-300 hover-lift">
                  <div class="flex items-center justify-between mb-5">
                    <div class="w-12 h-12 rounded-xl bg-error/15 flex items-center justify-center">
                      <svg class="w-7 h-7 text-error" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                        <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M12 8v4m0 4h.01M21 12a9 9 0 11-18 0 9 9 0 0118 0z" />
                      </svg>
                    </div>
                    <span class="text-sm font-medium text-base-content/50">Failed</span>
                  </div>
                  <p class="text-3xl font-bold text-base-content">
                    {@failed_stats.count}
                  </p>
                  <div class="flex items-center gap-2 mt-3">
                    <%= if @failed_stats.count > 0 do %>
                      <span class="text-sm text-error">GH₵ {format_delimited(@failed_stats.total)} lost</span>
                    <% else %>
                      <span class="text-sm text-success">No failures</span>
                    <% end %>
                  </div>
                </div>
              </div>

              <%!-- MTD Stats Row --%>
              <div class="bento-card p-6 mb-6 animate-reveal animate-delay-300">
                <div class="flex items-center justify-between mb-4">
                  <h3 class="font-semibold text-base-content">Month to Date</h3>
                  <span class="text-sm text-base-content/50">{current_month_name()}</span>
                </div>
                <div class="grid grid-cols-1 sm:grid-cols-3 gap-4 sm:gap-6">
                  <div>
                    <p class="text-sm text-base-content/50 mb-1">Total Revenue</p>
                    <p class="text-2xl font-bold text-base-content">GH₵ {format_delimited(@mtd_stats.mtd_total)}</p>
                  </div>
                  <div>
                    <p class="text-sm text-base-content/50 mb-1">Transactions</p>
                    <p class="text-2xl font-bold text-base-content">{@mtd_stats.mtd_count}</p>
                  </div>
                  <div>
                    <p class="text-sm text-base-content/50 mb-1">Daily Average</p>
                    <p class="text-2xl font-bold text-base-content">GH₵ {format_delimited(@mtd_stats.daily_average)}</p>
                  </div>
                </div>
              </div>

              <%!-- Fees Breakdown Widget --%>
              <div class="bento-card p-6 mb-6 animate-reveal animate-delay-500 hover-lift">
                <div class="flex items-center justify-between mb-4">
                  <h3 class="font-semibold text-base-content">Fees Breakdown</h3>
                  <span class="text-sm text-base-content/50">{period_label(@selected_period)}</span>
                </div>
                <div class="space-y-4">
                  <%!-- Gross Revenue --%>
                  <div class="flex items-center justify-between">
                    <div class="flex items-center gap-3">
                      <div class="w-8 h-8 rounded-lg bg-success/10 flex items-center justify-center">
                        <svg class="w-4 h-4 text-success" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                          <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M12 8c-1.657 0-3 .895-3 2s1.343 2 3 2 3 .895 3 2-1.343 2-3 2m0-8c1.11 0 2.08.402 2.599 1M12 8V7m0 1v8m0 0v1m0-1c-1.11 0-2.08-.402-2.599-1M21 12a9 9 0 11-18 0 9 9 0 0118 0z" />
                        </svg>
                      </div>
                      <span class="text-sm text-base-content/70">Gross Revenue</span>
                    </div>
                    <span class="font-semibold text-base-content">GH₵ {format_delimited(@fees_breakdown.gross)}</span>
                  </div>
                  <%!-- Fees --%>
                  <div class="flex items-center justify-between">
                    <div class="flex items-center gap-3">
                      <div class="w-8 h-8 rounded-lg bg-warning/10 flex items-center justify-center">
                        <svg class="w-4 h-4 text-warning" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                          <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M15 12H9m12 0a9 9 0 11-18 0 9 9 0 0118 0z" />
                        </svg>
                      </div>
                      <span class="text-sm text-base-content/70">Processing Fees ({format_fee_percentage(@fees_breakdown.fee_percentage)})</span>
                    </div>
                    <span class="font-semibold text-warning">- GH₵ {format_delimited(@fees_breakdown.fees)}</span>
                  </div>
                  <%!-- Divider --%>
                  <div class="border-t border-base-content/10"></div>
                  <%!-- Net Revenue --%>
                  <div class="flex items-center justify-between">
                    <div class="flex items-center gap-3">
                      <div class="w-8 h-8 rounded-lg bg-primary/10 flex items-center justify-center">
                        <svg class="w-4 h-4 text-primary" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                          <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M9 12l2 2 4-4m6 2a9 9 0 11-18 0 9 9 0 0118 0z" />
                        </svg>
                      </div>
                      <span class="text-sm font-medium text-base-content">Net Revenue</span>
                    </div>
                    <span class="font-bold text-lg text-primary">GH₵ {format_delimited(@fees_breakdown.net)}</span>
                  </div>
                </div>
              </div>

              <%!-- Recent Payments Table --%>
              <div class="bento-card animate-reveal animate-delay-500">
                <div class="flex items-center justify-between px-6 py-4 border-b border-base-content/10">
                  <h2 class="text-lg font-semibold text-base-content">Recent Payments</h2>
                  <%= if @merchant_id do %>
                    <a href={~p"/merchant/transactions/#{@merchant_id}"} class="text-sm font-medium text-primary hover:text-primary/80">
                      View All →
                    </a>
                  <% end %>
                </div>

                <%= if @payments == [] do %>
                  <div class="py-16 text-center">
                    <div class="w-16 h-16 mx-auto mb-4 rounded-2xl bg-base-200 flex items-center justify-center">
                      <svg class="w-8 h-8 text-base-content/40" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                        <path stroke-linecap="round" stroke-linejoin="round" stroke-width="1.5" d="M20 13V6a2 2 0 00-2-2H6a2 2 0 00-2 2v7m16 0v5a2 2 0 01-2 2H6a2 2 0 01-2-2v-5m16 0h-2.586a1 1 0 00-.707.293l-2.414 2.414a1 1 0 01-.707.293h-3.172a1 1 0 01-.707-.293l-2.414-2.414A1 1 0 006.586 13H4" />
                      </svg>
                    </div>
                    <p class="text-base-content/70 font-medium">No payments yet today</p>
                    <p class="text-base-content/50 text-sm mt-1">Payments will appear here in real-time</p>
                  </div>
                <% else %>
                  <div class="divide-y divide-base-content/10">
                    <div :for={payment <- @payments} class="flex items-center justify-between px-6 py-4 hover:bg-base-200/50 transition-colors">
                      <div class="flex items-center gap-4">
                        <div class={status_avatar_class(payment.status)}>
                          {String.slice(payment.customer_phone || "U", -2, 2)}
                        </div>
                        <div>
                          <p class="font-medium text-base-content">{mask_phone(payment.customer_phone)}</p>
                          <p class="text-sm text-base-content/50">{String.slice(payment.id, 0..7)}</p>
                        </div>
                      </div>
                      <div class="text-right">
                        <p class="font-semibold text-base-content">GH₵ {format_delimited(payment.amount)}</p>
                        <span class={status_badge_class(payment.status)}>
                          {status_text(payment.status)}
                        </span>
                      </div>
                    </div>
                  </div>
                <% end %>
              </div>
            </div>

            <%!-- Right Column: Action Items & Insights --%>
            <div class="col-span-12 lg:col-span-4 space-y-6">

              <%!-- Merchant Card --%>
              <div class="fintech-gradient-purple rounded-2xl p-6 text-primary-content shadow-lg animate-reveal hover-lift">
                <div class="flex items-center justify-between mb-8">
                  <div class="flex items-center gap-2">
                    <div class="w-8 h-8 rounded-lg bg-primary-content/20 flex items-center justify-center">
                      <svg class="w-5 h-5" fill="currentColor" viewBox="0 0 24 24">
                        <path d="M12 2L2 7l10 5 10-5-10-5zM2 17l10 5 10-5M2 12l10 5 10-5"></path>
                      </svg>
                    </div>
                    <span class="font-bold text-lg">InsurLedger</span>
                  </div>
                  <span class="text-sm font-medium bg-primary-content/20 px-3 py-1 rounded-full">Merchant</span>
                </div>

                <div class="mb-4">
                  <p class="text-primary-content/70 text-sm mb-1">Available Balance</p>
                  <p class="text-3xl font-bold">GH₵ {format_delimited(@balance)}</p>
                </div>

                <div class="flex items-center justify-between">
                  <div>
                    <p class="text-primary-content/70 text-xs">Merchant ID</p>
                    <p class="font-mono text-sm">{String.slice(@merchant_id || "--------", 0..7)}</p>
                  </div>
                  <div class="text-right">
                    <p class="text-primary-content/70 text-xs">Status</p>
                    <p class="font-medium">Active</p>
                  </div>
                </div>
              </div>

              <%!-- Settlement Status Widget --%>
              <div class="bento-card p-6 animate-reveal animate-delay-100 hover-lift">
                <div class="flex items-center justify-between mb-4">
                  <h3 class="font-semibold text-base-content">Settlement Status</h3>
                  <span class={settlement_status_badge(@settlement_info.status)}>
                    {settlement_status_text(@settlement_info.status)}
                  </span>
                </div>
                <div class="space-y-4">
                  <%!-- Pending Amount --%>
                  <div class="bg-base-200/50 rounded-xl p-4">
                    <p class="text-sm text-base-content/50 mb-1">Pending Settlement</p>
                    <p class="text-2xl font-bold text-base-content">GH₵ {format_delimited(@settlement_info.pending_amount)}</p>
                  </div>
                  <%!-- Settlement Dates --%>
                  <div class="grid grid-cols-2 gap-4">
                    <div>
                      <p class="text-xs text-base-content/50 mb-1">Last Settled</p>
                      <p class="text-sm font-medium text-base-content">
                        {format_settlement_date(@settlement_info.last_settlement)}
                      </p>
                    </div>
                    <div>
                      <p class="text-xs text-base-content/50 mb-1">Next Settlement</p>
                      <p class="text-sm font-medium text-base-content">
                        {format_settlement_date(@settlement_info.next_settlement)}
                      </p>
                    </div>
                  </div>
                  <%!-- Settlement Progress Indicator --%>
                  <%= if @settlement_info.status == :scheduled do %>
                    <div class="flex items-center gap-2 text-sm text-success">
                      <svg class="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                        <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M9 12l2 2 4-4m6 2a9 9 0 11-18 0 9 9 0 0118 0z" />
                      </svg>
                      <span>Settlement scheduled</span>
                    </div>
                  <% end %>
                </div>
              </div>

              <%!-- Action Items --%>
              <%= if @action_items != [] do %>
                <div class="bento-card p-6 animate-reveal animate-delay-200 hover-lift neon-border-warning">
                  <div class="flex items-center justify-between mb-4">
                    <h3 class="font-semibold text-lg text-base-content">Action Items</h3>
                    <span class="text-xs font-medium bg-warning/20 text-warning px-2 py-1 rounded-full">
                      {length(@action_items)} pending
                    </span>
                  </div>
                  <div class="space-y-3">
                    <div :for={item <- @action_items} class="flex items-start gap-3 p-3 rounded-xl bg-base-200/50">
                      <div class={action_item_icon_class(item.priority)}>
                        {action_item_icon(item.type)}
                      </div>
                      <div class="flex-1 min-w-0">
                        <p class="font-medium text-sm text-base-content">{action_item_title(item)}</p>
                        <p class="text-xs text-base-content/50 mt-0.5">{action_item_description(item)}</p>
                      </div>
                    </div>
                  </div>
                </div>
              <% end %>

              <%!-- Customer Insights --%>
              <div class="bento-card p-6 animate-reveal animate-delay-300 hover-lift">
                <h3 class="font-semibold text-lg text-base-content mb-5">Customer Insights</h3>
                <div class="space-y-4">
                  <div class="flex items-center justify-between">
                    <span class="text-sm text-base-content/70">Unique Customers</span>
                    <span class="font-semibold text-base-content">{@customer_insights.unique_customers}</span>
                  </div>
                  <div class="flex items-center justify-between">
                    <span class="text-sm text-base-content/70">New Customers</span>
                    <span class="font-semibold text-success">{@customer_insights.new_customers}</span>
                  </div>
                  <div class="flex items-center justify-between">
                    <span class="text-sm text-base-content/70">Repeat Rate</span>
                    <span class="font-semibold text-base-content">{format_percentage(@customer_insights.repeat_rate)}</span>
                  </div>
                </div>

                <%= if @customer_insights.top_customers != [] do %>
                  <div class="mt-5 pt-5 border-t border-base-content/10">
                    <p class="text-sm font-medium text-base-content mb-3">Top Customers</p>
                    <div class="space-y-2">
                      <div :for={{customer, idx} <- Enum.with_index(@customer_insights.top_customers, 1)} class="flex items-center justify-between text-sm">
                        <div class="flex items-center gap-2">
                          <span class="w-5 h-5 rounded-full bg-primary/20 text-primary flex items-center justify-center text-xs font-bold">{idx}</span>
                          <span class="text-base-content/70">{mask_phone(customer.phone)}</span>
                        </div>
                        <span class="font-medium text-base-content">GH₵ {format_delimited(customer.total)}</span>
                      </div>
                    </div>
                  </div>
                <% end %>
              </div>

              <%!-- Quick Actions --%>
              <div class="bento-card p-6 animate-reveal animate-delay-300 hover-lift">
                <h3 class="font-semibold text-lg text-base-content mb-5">Quick Actions</h3>
                <div class="grid grid-cols-2 gap-4">
                  <%= if @merchant_id do %>
                    <a href={~p"/merchant/transactions/#{@merchant_id}"} class="flex flex-col items-center justify-center p-5 rounded-xl glass-card hover:bg-primary/10 hover:text-primary transition-all group tap-scale">
                      <svg class="w-7 h-7 text-base-content/50 group-hover:text-primary mb-3" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                        <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M9 5H7a2 2 0 00-2 2v12a2 2 0 002 2h10a2 2 0 002-2V7a2 2 0 00-2-2h-2M9 5a2 2 0 002 2h2a2 2 0 002-2M9 5a2 2 0 012-2h2a2 2 0 012 2" />
                      </svg>
                      <span class="text-sm font-medium text-base-content/70 group-hover:text-primary">History</span>
                    </a>
                    <a href={~p"/merchant/settings/#{@merchant_id}"} class="flex flex-col items-center justify-center p-5 rounded-xl glass-card hover:bg-primary/10 hover:text-primary transition-all group tap-scale">
                      <svg class="w-7 h-7 text-base-content/50 group-hover:text-primary mb-3" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                        <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M10.325 4.317c.426-1.756 2.924-1.756 3.35 0a1.724 1.724 0 002.573 1.066c1.543-.94 3.31.826 2.37 2.37a1.724 1.724 0 001.065 2.572c1.756.426 1.756 2.924 0 3.35a1.724 1.724 0 00-1.066 2.573c.94 1.543-.826 3.31-2.37 2.37a1.724 1.724 0 00-2.572 1.065c-.426 1.756-2.924 1.756-3.35 0a1.724 1.724 0 00-2.573-1.066c-1.543.94-3.31-.826-2.37-2.37a1.724 1.724 0 00-1.065-2.572c-1.756-.426-1.756-2.924 0-3.35a1.724 1.724 0 001.066-2.573c-.94-1.543.826-3.31 2.37-2.37.996.608 2.296.07 2.572-1.065z" />
                        <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M15 12a3 3 0 11-6 0 3 3 0 016 0z" />
                      </svg>
                      <span class="text-sm font-medium text-base-content/70 group-hover:text-primary">Settings</span>
                    </a>
                  <% else %>
                    <div class="col-span-2 text-center py-6">
                      <p class="text-base-content/50 text-sm">Select a merchant to view actions</p>
                    </div>
                  <% end %>
                </div>
              </div>

              <%!-- Activity Summary --%>
              <div class="bento-card p-6 animate-reveal animate-delay-500 hover-lift">
                <h3 class="font-semibold text-lg text-base-content mb-5">Activity Summary</h3>
                <div class="space-y-5">
                  <div class="flex items-center justify-between">
                    <div class="flex items-center gap-4">
                      <div class="w-12 h-12 rounded-xl bg-success/15 flex items-center justify-center fintech-glow-green">
                        <svg class="w-7 h-7 text-success" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                          <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M5 13l4 4L19 7" />
                        </svg>
                      </div>
                      <div>
                        <p class="font-medium text-base-content">Completed</p>
                        <p class="text-sm text-base-content/50">Successful payments</p>
                      </div>
                    </div>
                    <span class="font-semibold text-lg text-success">{count_by_status(@payments, :completed)}</span>
                  </div>
                  <div class="flex items-center justify-between">
                    <div class="flex items-center gap-4">
                      <div class="w-12 h-12 rounded-xl bg-warning/15 flex items-center justify-center fintech-glow-warning">
                        <svg class="w-7 h-7 text-warning" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                          <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M12 8v4l3 3m6-3a9 9 0 11-18 0 9 9 0 0118 0z" />
                        </svg>
                      </div>
                      <div>
                        <p class="font-medium text-base-content">Pending</p>
                        <p class="text-sm text-base-content/50">Awaiting confirmation</p>
                      </div>
                    </div>
                    <span class="font-semibold text-lg text-warning">{count_by_status(@payments, :pending)}</span>
                  </div>
                </div>
              </div>

            </div>
          </div>
        </div>
        <% end %>
      </:content>
    </MerchantLayout.console>
    """
  end

  # Trend Badge Component
  defp render_trend_badge(assigns) do
    case assigns.comparison_stats do
      %{trend: :up, change_percent: change} when change > 0 ->
        assigns = assign(assigns, :change, change)
        ~H"""
        <span class="inline-flex items-center px-2.5 py-1 rounded-full text-xs font-medium bg-success/10 text-success">
          <svg class="w-3.5 h-3.5 mr-1" fill="currentColor" viewBox="0 0 20 20">
            <path fill-rule="evenodd" d="M5.293 9.707a1 1 0 010-1.414l4-4a1 1 0 011.414 0l4 4a1 1 0 01-1.414 1.414L11 7.414V15a1 1 0 11-2 0V7.414L6.707 9.707a1 1 0 01-1.414 0z" clip-rule="evenodd" />
          </svg>
          {Float.round(@change, 1)}% vs previous
        </span>
        """

      %{trend: :down, change_percent: change} when change < 0 ->
        assigns = assign(assigns, :change, abs(change))
        ~H"""
        <span class="inline-flex items-center px-2.5 py-1 rounded-full text-xs font-medium bg-error/10 text-error">
          <svg class="w-3.5 h-3.5 mr-1" fill="currentColor" viewBox="0 0 20 20">
            <path fill-rule="evenodd" d="M14.707 10.293a1 1 0 010 1.414l-4 4a1 1 0 01-1.414 0l-4-4a1 1 0 111.414-1.414L9 12.586V5a1 1 0 012 0v7.586l2.293-2.293a1 1 0 011.414 0z" clip-rule="evenodd" />
          </svg>
          {Float.round(@change, 1)}% vs previous
        </span>
        """

      _ ->
        ~H"""
        <span class="inline-flex items-center px-2.5 py-1 rounded-full text-xs font-medium bg-primary/10 text-primary">
          {period_label(@selected_period)}
        </span>
        """
    end
  end

  # Helper Functions

  defp period_label(:today), do: "Today"
  defp period_label(:week), do: "7 Days"
  defp period_label(:month), do: "30 Days"

  defp current_month_name do
    Date.utc_today() |> Calendar.strftime("%B %Y")
  end

  defp format_delimited(amount) when is_integer(amount) do
    cedis = div(amount, 100)
    pesewas = rem(amount, 100)

    cedis_str =
      cedis
      |> Integer.to_string()
      |> String.to_charlist()
      |> Enum.reverse()
      |> Enum.chunk_every(3)
      |> Enum.intersperse(~c",")
      |> List.flatten()
      |> Enum.reverse()
      |> List.to_string()

    "#{cedis_str}.#{String.pad_leading(Integer.to_string(pesewas), 2, "0")}"
  end
  defp format_delimited(_), do: "0.00"

  defp format_percentage(rate) when is_float(rate) do
    "#{Float.round(rate * 100, 1)}%"
  end
  defp format_percentage(_), do: "0%"

  defp format_fee_percentage(percentage) when is_float(percentage) do
    "#{Float.round(percentage, 1)}%"
  end
  defp format_fee_percentage(percentage) when is_integer(percentage) do
    "#{percentage}%"
  end
  defp format_fee_percentage(_), do: "0%"

  defp mask_phone(nil), do: "+233 *** ***"
  defp mask_phone(phone) do
    if String.length(phone) >= 10 do
      prefix = String.slice(phone, 0, 7)
      suffix = String.slice(phone, -2, 2)
      "#{prefix}***#{suffix}"
    else
      phone
    end
  end

  defp status_text(:pending), do: "Pending"
  defp status_text(:completed), do: "Completed"
  defp status_text(:failed), do: "Failed"
  defp status_text(status), do: to_string(status) |> String.capitalize()

  defp status_badge_class(:pending), do: "inline-flex px-2 py-0.5 rounded-full text-xs font-medium bg-warning/10 text-warning"
  defp status_badge_class(:completed), do: "inline-flex px-2 py-0.5 rounded-full text-xs font-medium bg-success/10 text-success"
  defp status_badge_class(:failed), do: "inline-flex px-2 py-0.5 rounded-full text-xs font-medium bg-error/10 text-error"
  defp status_badge_class(_), do: "inline-flex px-2 py-0.5 rounded-full text-xs font-medium bg-base-200 text-base-content/70"

  defp status_avatar_class(:completed), do: "w-10 h-10 rounded-xl bg-success/20 text-success flex items-center justify-center font-semibold text-sm"
  defp status_avatar_class(:pending), do: "w-10 h-10 rounded-xl bg-warning/20 text-warning flex items-center justify-center font-semibold text-sm"
  defp status_avatar_class(:failed), do: "w-10 h-10 rounded-xl bg-error/20 text-error flex items-center justify-center font-semibold text-sm"
  defp status_avatar_class(_), do: "w-10 h-10 rounded-xl bg-base-200 text-base-content/70 flex items-center justify-center font-semibold text-sm"

  defp count_by_status(payments, status) do
    Enum.count(payments, fn p -> p.status == status end)
  end

  # Action Items Helpers
  defp action_item_icon_class(:high), do: "w-8 h-8 rounded-lg bg-error/20 text-error flex items-center justify-center flex-shrink-0"
  defp action_item_icon_class(:medium), do: "w-8 h-8 rounded-lg bg-warning/20 text-warning flex items-center justify-center flex-shrink-0"
  defp action_item_icon_class(_), do: "w-8 h-8 rounded-lg bg-info/20 text-info flex items-center justify-center flex-shrink-0"

  defp action_item_icon(:pending_payment) do
    Phoenix.HTML.raw(~s(<svg class="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24"><path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M12 8v4l3 3m6-3a9 9 0 11-18 0 9 9 0 0118 0z" /></svg>))
  end
  defp action_item_icon(:failed_transaction) do
    Phoenix.HTML.raw(~s(<svg class="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24"><path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M12 8v4m0 4h.01M21 12a9 9 0 11-18 0 9 9 0 0118 0z" /></svg>))
  end
  defp action_item_icon(_) do
    Phoenix.HTML.raw(~s(<svg class="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24"><path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M13 16h-1v-4h-1m1-4h.01M21 12a9 9 0 11-18 0 9 9 0 0118 0z" /></svg>))
  end

  defp action_item_title(%{type: :pending_payment, count: count}), do: "#{count} pending payment(s)"
  defp action_item_title(%{type: :failed_transaction, count: count}), do: "#{count} failed transaction(s)"
  defp action_item_title(%{type: type, count: count}), do: "#{count} #{type}"

  defp action_item_description(%{type: :pending_payment}), do: "Review and process pending payments"
  defp action_item_description(%{type: :failed_transaction}), do: "Review failed transactions for issues"
  defp action_item_description(_), do: "Requires attention"

  # Settlement Status Helpers
  defp settlement_status_badge(:scheduled), do: "text-xs font-medium bg-success/20 text-success px-2 py-1 rounded-full"
  defp settlement_status_badge(:pending), do: "text-xs font-medium bg-warning/20 text-warning px-2 py-1 rounded-full"
  defp settlement_status_badge(_), do: "text-xs font-medium bg-base-200 text-base-content/50 px-2 py-1 rounded-full"

  defp settlement_status_text(:scheduled), do: "Scheduled"
  defp settlement_status_text(:pending), do: "Pending"
  defp settlement_status_text(:none), do: "No Activity"
  defp settlement_status_text(_), do: "Unknown"

  defp format_settlement_date(nil), do: "—"
  defp format_settlement_date(date) when is_struct(date, Date) do
    Calendar.strftime(date, "%b %d, %Y")
  end
  defp format_settlement_date(_), do: "—"
end
