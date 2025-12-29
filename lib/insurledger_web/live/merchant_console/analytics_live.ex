defmodule InsurLedgerWeb.MerchantConsole.AnalyticsLive do
  use InsurLedgerWeb, :live_view

  alias InsurLedger.{MerchantConsole, Merchants}
  alias InsurLedgerWeb.MerchantLayout

  @periods [:today, :week, :month]

  @impl true
  def mount(_params, session, socket) do
    merchant_id = session["merchant_id"]

    socket =
      socket
      |> assign(:page_title, "Analytics")
      |> assign(:merchant_id, merchant_id)
      |> assign(:merchant, nil)
      |> assign(:selected_period, :week)
      |> assign(:balance, 0)
      |> assign(:stats, %{total_today: 0, transaction_count_today: 0, average_transaction: 0})
      |> assign(:comparison_stats, nil)
      |> assign(:daily_revenue, [])
      |> assign(:failed_stats, %{count: 0, total: 0, reasons: %{}})
      |> assign(:fees_breakdown, %{gross: 0, fees: 0, net: 0, fee_percentage: 0.0})
      |> assign(:settlement_info, %{last_settlement: nil, next_settlement: nil, pending_amount: 0, status: :pending})
      |> assign(:mtd_stats, %{mtd_total: 0, mtd_count: 0, daily_average: 0})
      |> assign(:customer_insights, %{unique_customers: 0, new_customers: 0, repeat_rate: 0.0, top_customers: []})
      |> assign(:loading, true)

    if connected?(socket) && merchant_id do
      MerchantConsole.subscribe(merchant_id)
      send(self(), :load_data)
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
        daily_revenue = MerchantConsole.get_daily_revenue(merchant_id, days: 30)
        failed_stats = MerchantConsole.get_failed_transaction_stats(merchant_id, period)
        fees_breakdown = MerchantConsole.get_fees_breakdown(merchant_id, period)
        settlement_info = MerchantConsole.get_settlement_info(merchant_id)
        mtd_stats = MerchantConsole.get_mtd_stats(merchant_id)
        customer_insights = MerchantConsole.get_customer_insights(merchant_id, period)

        balance = case MerchantConsole.get_merchant_balance(merchant_id) do
          {:ok, b} -> b
          _ -> 0
        end

        socket =
          socket
          |> assign(:merchant, merchant)
          |> assign(:balance, balance)
          |> assign(:stats, stats)
          |> assign(:comparison_stats, comparison_stats)
          |> assign(:daily_revenue, daily_revenue)
          |> assign(:failed_stats, failed_stats)
          |> assign(:fees_breakdown, fees_breakdown)
          |> assign(:settlement_info, settlement_info)
          |> assign(:mtd_stats, mtd_stats)
          |> assign(:customer_insights, customer_insights)
          |> assign(:loading, false)

        {:noreply, socket}
    end
  end

  @impl true
  def handle_info({:new_payment, _payment}, socket) do
    # Refresh data on new payment
    send(self(), :load_data)
    {:noreply, socket}
  end

  def handle_info({:payment_updated, _payment}, socket) do
    # Refresh data on payment update
    send(self(), :load_data)
    {:noreply, socket}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <MerchantLayout.console
      merchant={@merchant}
      merchant_id={@merchant_id}
      active_page={:analytics}
      balance={@balance}
    >
      <:page_title>Analytics</:page_title>
      <:subtitle>Detailed business insights and performance metrics</:subtitle>

      <:content>
        <div class="space-y-6">
          <%!-- Period Selector --%>
          <div class="flex items-center justify-between">
            <h2 class="text-lg font-semibold text-base-content">Performance Analytics</h2>
            <div class="flex items-center gap-2 bg-base-200 p-1 rounded-xl">
              <button
                :for={period <- [:today, :week, :month]}
                phx-click="change_period"
                phx-value-period={period}
                class={"px-4 py-2 text-sm font-medium rounded-lg transition-all " <>
                  if(@selected_period == period,
                    do: "bg-primary text-primary-content shadow-sm",
                    else: "text-base-content/70 hover:text-base-content hover:bg-base-300"
                  )}
              >
                {period_label(period)}
              </button>
            </div>
          </div>

          <%!-- Revenue Chart (Full Width) --%>
          <div class="bg-base-100 rounded-2xl border border-base-content/10 shadow-sm p-6">
            <div class="flex items-center justify-between mb-6">
              <div>
                <h3 class="font-semibold text-lg text-base-content">Revenue Trend</h3>
                <p class="text-sm text-base-content/50 mt-1">Last 30 days performance</p>
              </div>
              {render_trend_badge(assigns)}
            </div>
            <div
              id="analytics-revenue-chart"
              phx-hook="RevenueChart"
              data-revenue={Jason.encode!(@daily_revenue)}
              class="h-64"
            >
              <canvas></canvas>
            </div>
          </div>

          <div class="grid grid-cols-12 gap-6">
            <%!-- Left Column --%>
            <div class="col-span-12 lg:col-span-8 space-y-6">

              <%!-- Key Metrics Grid --%>
              <div class="grid grid-cols-2 md:grid-cols-4 gap-4">
                <%!-- Total Revenue --%>
                <div class="bg-base-100 rounded-2xl p-5 border border-base-content/10 shadow-sm">
                  <div class="flex items-center justify-between mb-3">
                    <div class="w-10 h-10 rounded-xl bg-primary/10 flex items-center justify-center">
                      <svg class="w-5 h-5 text-primary" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                        <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M12 8c-1.657 0-3 .895-3 2s1.343 2 3 2 3 .895 3 2-1.343 2-3 2m0-8c1.11 0 2.08.402 2.599 1M12 8V7m0 1v8m0 0v1m0-1c-1.11 0-2.08-.402-2.599-1M21 12a9 9 0 11-18 0 9 9 0 0118 0z" />
                      </svg>
                    </div>
                  </div>
                  <p class="text-xs text-base-content/50 mb-1">Total Revenue</p>
                  <p class="text-xl font-bold text-base-content">GH₵ {format_delimited(@stats.total_today)}</p>
                </div>

                <%!-- Transactions --%>
                <div class="bg-base-100 rounded-2xl p-5 border border-base-content/10 shadow-sm">
                  <div class="flex items-center justify-between mb-3">
                    <div class="w-10 h-10 rounded-xl bg-info/10 flex items-center justify-center">
                      <svg class="w-5 h-5 text-info" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                        <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M9 5H7a2 2 0 00-2 2v12a2 2 0 002 2h10a2 2 0 002-2V7a2 2 0 00-2-2h-2M9 5a2 2 0 002 2h2a2 2 0 002-2M9 5a2 2 0 012-2h2a2 2 0 012 2" />
                      </svg>
                    </div>
                  </div>
                  <p class="text-xs text-base-content/50 mb-1">Transactions</p>
                  <p class="text-xl font-bold text-base-content">{@stats.transaction_count_today}</p>
                </div>

                <%!-- Average Transaction --%>
                <div class="bg-base-100 rounded-2xl p-5 border border-base-content/10 shadow-sm">
                  <div class="flex items-center justify-between mb-3">
                    <div class="w-10 h-10 rounded-xl bg-success/10 flex items-center justify-center">
                      <svg class="w-5 h-5 text-success" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                        <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M13 7h8m0 0v8m0-8l-8 8-4-4-6 6" />
                      </svg>
                    </div>
                  </div>
                  <p class="text-xs text-base-content/50 mb-1">Avg. Transaction</p>
                  <p class="text-xl font-bold text-base-content">GH₵ {format_delimited(@stats.average_transaction)}</p>
                </div>

                <%!-- Failed Count --%>
                <div class="bg-base-100 rounded-2xl p-5 border border-base-content/10 shadow-sm">
                  <div class="flex items-center justify-between mb-3">
                    <div class="w-10 h-10 rounded-xl bg-error/10 flex items-center justify-center">
                      <svg class="w-5 h-5 text-error" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                        <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M12 8v4m0 4h.01M21 12a9 9 0 11-18 0 9 9 0 0118 0z" />
                      </svg>
                    </div>
                  </div>
                  <p class="text-xs text-base-content/50 mb-1">Failed</p>
                  <p class="text-xl font-bold text-base-content">{@failed_stats.count}</p>
                </div>
              </div>

              <%!-- Fees Breakdown --%>
              <div class="bg-base-100 rounded-2xl border border-base-content/10 shadow-sm p-6">
                <h3 class="font-semibold text-lg text-base-content mb-5">Fees Breakdown</h3>
                <div class="grid grid-cols-2 md:grid-cols-4 gap-4 md:gap-6">
                  <div>
                    <p class="text-sm text-base-content/50 mb-1">Gross Revenue</p>
                    <p class="text-2xl font-bold text-base-content">GH₵ {format_delimited(@fees_breakdown.gross)}</p>
                  </div>
                  <div>
                    <p class="text-sm text-base-content/50 mb-1">Platform Fees</p>
                    <p class="text-2xl font-bold text-error">- GH₵ {format_delimited(@fees_breakdown.fees)}</p>
                  </div>
                  <div>
                    <p class="text-sm text-base-content/50 mb-1">Fee Rate</p>
                    <p class="text-2xl font-bold text-base-content">{format_percentage(@fees_breakdown.fee_percentage)}</p>
                  </div>
                  <div>
                    <p class="text-sm text-base-content/50 mb-1">Net Revenue</p>
                    <p class="text-2xl font-bold text-success">GH₵ {format_delimited(@fees_breakdown.net)}</p>
                  </div>
                </div>

                <%!-- Visual Fee Bar --%>
                <div class="mt-6">
                  <div class="h-4 rounded-full bg-base-200 overflow-hidden flex">
                    <div
                      class="bg-success h-full transition-all"
                      style={"width: #{100 - @fees_breakdown.fee_percentage}%"}
                    ></div>
                    <div
                      class="bg-error h-full transition-all"
                      style={"width: #{@fees_breakdown.fee_percentage}%"}
                    ></div>
                  </div>
                  <div class="flex justify-between mt-2 text-xs text-base-content/50">
                    <span>Net Revenue ({format_percentage(100 - @fees_breakdown.fee_percentage)})</span>
                    <span>Fees ({format_percentage(@fees_breakdown.fee_percentage)})</span>
                  </div>
                </div>
              </div>

              <%!-- Failed Transactions Analysis --%>
              <%= if @failed_stats.count > 0 do %>
                <div class="bg-base-100 rounded-2xl border border-base-content/10 shadow-sm p-6">
                  <div class="flex items-center justify-between mb-5">
                    <h3 class="font-semibold text-lg text-base-content">Failed Transactions Analysis</h3>
                    <span class="text-sm font-medium bg-error/10 text-error px-3 py-1 rounded-full">
                      {format_percentage(failure_rate(@failed_stats, @stats))} failure rate
                    </span>
                  </div>

                  <div class="grid grid-cols-2 gap-6 mb-6">
                    <div>
                      <p class="text-sm text-base-content/50 mb-1">Failed Count</p>
                      <p class="text-2xl font-bold text-error">{@failed_stats.count}</p>
                    </div>
                    <div>
                      <p class="text-sm text-base-content/50 mb-1">Total Lost</p>
                      <p class="text-2xl font-bold text-error">GH₵ {format_delimited(@failed_stats.total)}</p>
                    </div>
                  </div>

                  <%= if map_size(@failed_stats.reasons) > 0 do %>
                    <div class="border-t border-base-content/10 pt-5">
                      <p class="text-sm font-medium text-base-content mb-3">Failure Reasons</p>
                      <div class="space-y-3">
                        <div :for={{reason, count} <- @failed_stats.reasons} class="flex items-center justify-between">
                          <div class="flex items-center gap-3">
                            <div class="w-2 h-2 rounded-full bg-error"></div>
                            <span class="text-sm text-base-content/70">{reason}</span>
                          </div>
                          <span class="text-sm font-medium text-base-content">{count}</span>
                        </div>
                      </div>
                    </div>
                  <% end %>
                </div>
              <% end %>

              <%!-- Month to Date Stats --%>
              <div class="bg-base-100 rounded-2xl p-6 border border-base-content/10 shadow-sm">
                <div class="flex items-center justify-between mb-4">
                  <h3 class="font-semibold text-lg text-base-content">Month to Date</h3>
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
            </div>

            <%!-- Right Column --%>
            <div class="col-span-12 lg:col-span-4 space-y-6">

              <%!-- Settlement Info --%>
              <div class="bg-base-100 rounded-2xl border border-base-content/10 shadow-sm p-6">
                <h3 class="font-semibold text-lg text-base-content mb-5">Settlement Info</h3>
                <div class="space-y-4">
                  <div class="flex items-center justify-between">
                    <span class="text-sm text-base-content/70">Pending Amount</span>
                    <span class="font-semibold text-base-content">GH₵ {format_delimited(@settlement_info.pending_amount)}</span>
                  </div>
                  <div class="flex items-center justify-between">
                    <span class="text-sm text-base-content/70">Last Settlement</span>
                    <span class="font-medium text-base-content">{format_date(@settlement_info.last_settlement)}</span>
                  </div>
                  <div class="flex items-center justify-between">
                    <span class="text-sm text-base-content/70">Next Settlement</span>
                    <span class="font-medium text-primary">{format_date(@settlement_info.next_settlement)}</span>
                  </div>
                  <div class="flex items-center justify-between">
                    <span class="text-sm text-base-content/70">Status</span>
                    <span class={settlement_status_class(@settlement_info.status)}>
                      {settlement_status_text(@settlement_info.status)}
                    </span>
                  </div>
                </div>
              </div>

              <%!-- Customer Insights --%>
              <div class="bg-base-100 rounded-2xl border border-base-content/10 shadow-sm p-6">
                <h3 class="font-semibold text-lg text-base-content mb-5">Customer Insights</h3>
                <div class="space-y-4">
                  <div class="flex items-center justify-between">
                    <span class="text-sm text-base-content/70">Unique Customers</span>
                    <span class="font-semibold text-base-content">{@customer_insights.unique_customers}</span>
                  </div>
                  <div class="flex items-center justify-between">
                    <span class="text-sm text-base-content/70">New Customers</span>
                    <span class="font-semibold text-success">+{@customer_insights.new_customers}</span>
                  </div>
                  <div class="flex items-center justify-between">
                    <span class="text-sm text-base-content/70">Repeat Rate</span>
                    <span class="font-semibold text-base-content">{format_percentage(@customer_insights.repeat_rate)}</span>
                  </div>
                </div>

                <%!-- Repeat Rate Visual --%>
                <div class="mt-5 pt-5 border-t border-base-content/10">
                  <p class="text-sm text-base-content/50 mb-2">Customer Retention</p>
                  <div class="h-3 rounded-full bg-base-200 overflow-hidden">
                    <div
                      class="bg-primary h-full transition-all"
                      style={"width: #{@customer_insights.repeat_rate * 100}%"}
                    ></div>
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

              <%!-- Quick Links --%>
              <div class="bg-base-100 rounded-2xl border border-base-content/10 shadow-sm p-6">
                <h3 class="font-semibold text-lg text-base-content mb-5">Quick Links</h3>
                <div class="space-y-3">
                  <%= if @merchant_id do %>
                    <a href={~p"/merchant/dashboard/#{@merchant_id}"} class="flex items-center gap-3 p-3 rounded-xl bg-base-200/50 hover:bg-primary/10 transition-colors group">
                      <div class="w-10 h-10 rounded-xl bg-primary/10 flex items-center justify-center group-hover:bg-primary/20">
                        <svg class="w-5 h-5 text-primary" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                          <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M3 12l2-2m0 0l7-7 7 7M5 10v10a1 1 0 001 1h3m10-11l2 2m-2-2v10a1 1 0 01-1 1h-3m-6 0a1 1 0 001-1v-4a1 1 0 011-1h2a1 1 0 011 1v4a1 1 0 001 1m-6 0h6" />
                        </svg>
                      </div>
                      <div>
                        <p class="font-medium text-base-content">Dashboard</p>
                        <p class="text-xs text-base-content/50">Overview and recent activity</p>
                      </div>
                    </a>
                    <a href={~p"/merchant/transactions/#{@merchant_id}"} class="flex items-center gap-3 p-3 rounded-xl bg-base-200/50 hover:bg-primary/10 transition-colors group">
                      <div class="w-10 h-10 rounded-xl bg-info/10 flex items-center justify-center group-hover:bg-info/20">
                        <svg class="w-5 h-5 text-info" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                          <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M9 5H7a2 2 0 00-2 2v12a2 2 0 002 2h10a2 2 0 002-2V7a2 2 0 00-2-2h-2M9 5a2 2 0 002 2h2a2 2 0 002-2M9 5a2 2 0 012-2h2a2 2 0 012 2" />
                        </svg>
                      </div>
                      <div>
                        <p class="font-medium text-base-content">Transactions</p>
                        <p class="text-xs text-base-content/50">View all payments</p>
                      </div>
                    </a>
                  <% end %>
                </div>
              </div>
            </div>
          </div>
        </div>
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
        <span class="inline-flex items-center px-3 py-1.5 rounded-full text-sm font-medium bg-success/10 text-success">
          <svg class="w-4 h-4 mr-1.5" fill="currentColor" viewBox="0 0 20 20">
            <path fill-rule="evenodd" d="M5.293 9.707a1 1 0 010-1.414l4-4a1 1 0 011.414 0l4 4a1 1 0 01-1.414 1.414L11 7.414V15a1 1 0 11-2 0V7.414L6.707 9.707a1 1 0 01-1.414 0z" clip-rule="evenodd" />
          </svg>
          {Float.round(@change, 1)}% vs previous period
        </span>
        """

      %{trend: :down, change_percent: change} when change < 0 ->
        assigns = assign(assigns, :change, abs(change))
        ~H"""
        <span class="inline-flex items-center px-3 py-1.5 rounded-full text-sm font-medium bg-error/10 text-error">
          <svg class="w-4 h-4 mr-1.5" fill="currentColor" viewBox="0 0 20 20">
            <path fill-rule="evenodd" d="M14.707 10.293a1 1 0 010 1.414l-4 4a1 1 0 01-1.414 0l-4-4a1 1 0 111.414-1.414L9 12.586V5a1 1 0 012 0v7.586l2.293-2.293a1 1 0 011.414 0z" clip-rule="evenodd" />
          </svg>
          {Float.round(@change, 1)}% vs previous period
        </span>
        """

      _ ->
        ~H"""
        <span class="inline-flex items-center px-3 py-1.5 rounded-full text-sm font-medium bg-primary/10 text-primary">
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
  defp format_percentage(rate) when is_integer(rate) or is_number(rate) do
    "#{Float.round(rate * 1.0, 1)}%"
  end
  defp format_percentage(_), do: "0%"

  defp format_date(nil), do: "—"
  defp format_date(%Date{} = date), do: Calendar.strftime(date, "%b %d, %Y")
  defp format_date(_), do: "—"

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

  defp failure_rate(%{count: failed_count}, %{transaction_count_today: total}) when total > 0 do
    failed_count / (total + failed_count) * 100
  end
  defp failure_rate(_, _), do: 0.0

  defp settlement_status_text(:scheduled), do: "Scheduled"
  defp settlement_status_text(:pending), do: "Pending"
  defp settlement_status_text(:processing), do: "Processing"
  defp settlement_status_text(:completed), do: "Completed"
  defp settlement_status_text(status), do: to_string(status) |> String.capitalize()

  defp settlement_status_class(:scheduled), do: "inline-flex px-2 py-0.5 rounded-full text-xs font-medium bg-primary/10 text-primary"
  defp settlement_status_class(:pending), do: "inline-flex px-2 py-0.5 rounded-full text-xs font-medium bg-warning/10 text-warning"
  defp settlement_status_class(:processing), do: "inline-flex px-2 py-0.5 rounded-full text-xs font-medium bg-info/10 text-info"
  defp settlement_status_class(:completed), do: "inline-flex px-2 py-0.5 rounded-full text-xs font-medium bg-success/10 text-success"
  defp settlement_status_class(_), do: "inline-flex px-2 py-0.5 rounded-full text-xs font-medium bg-base-200 text-base-content/70"
end
