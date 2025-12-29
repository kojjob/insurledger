defmodule InsurLedgerWeb.MerchantConsole.TransactionsLive do
  @moduledoc """
  LiveView for the merchant transactions page.

  Provides:
  - Real-time payment transaction list
  - Filtering by status (pending, completed, failed)
  - Search by reference or phone number
  - Pagination
  - Transaction details modal
  """

  use InsurLedgerWeb, :live_view

  alias InsurLedger.{MerchantConsole, Merchants}
  alias InsurLedgerWeb.MerchantLayout

  @per_page 20

  @impl true
  def mount(_params, session, socket) do
    merchant_id = session["merchant_id"]

    socket =
      socket
      |> assign(:page_title, "Transactions")
      |> assign(:merchant_id, merchant_id)
      |> assign(:merchant, nil)
      |> assign(:payments, [])
      |> assign(:total_count, 0)
      |> assign(:page, 1)
      |> assign(:per_page, @per_page)
      |> assign(:status_filter, nil)
      |> assign(:search, "")
      |> assign(:loading, true)
      |> assign(:selected_payment, nil)
      |> assign(:show_details, false)

    if connected?(socket) && merchant_id do
      MerchantConsole.subscribe(merchant_id)
      send(self(), :load_data)
    end

    {:ok, socket}
  end

  @impl true
  def handle_params(%{"merchant_id" => merchant_id} = params, _uri, socket) do
    page = parse_page(params["page"])
    status_filter = parse_status(params["status"])

    socket =
      socket
      |> assign(:merchant_id, merchant_id)
      |> assign(:page, page)
      |> assign(:status_filter, status_filter)
      |> assign(:loading, true)

    if connected?(socket) do
      MerchantConsole.subscribe(merchant_id)
      send(self(), :load_data)
    end

    {:noreply, socket}
  end

  def handle_params(params, _uri, socket) do
    page = parse_page(params["page"])
    status_filter = parse_status(params["status"])

    socket =
      socket
      |> assign(:page, page)
      |> assign(:status_filter, status_filter)

    socket =
      if connected?(socket) && socket.assigns.merchant_id do
        do_load_data(socket)
      else
        socket
      end

    {:noreply, socket}
  end

  @impl true
  def handle_info(:load_data, socket) do
    {:noreply, do_load_data(socket)}
  end

  def handle_info({:new_payment, payment}, socket) do
    # Add new payment to the top if on first page
    if socket.assigns.page == 1 do
      payments = [payment | Enum.take(socket.assigns.payments, @per_page - 1)]
      total_count = socket.assigns.total_count + 1
      {:noreply, assign(socket, payments: payments, total_count: total_count)}
    else
      {:noreply, socket}
    end
  end

  def handle_info({:payment_updated, payment}, socket) do
    payments =
      Enum.map(socket.assigns.payments, fn p ->
        if p.id == payment.id, do: payment, else: p
      end)

    {:noreply, assign(socket, :payments, payments)}
  end

  # Private helper to load data synchronously - can be called from event handlers
  defp do_load_data(socket) do
    merchant_id = socket.assigns.merchant_id

    case Merchants.get_merchant(merchant_id) do
      nil ->
        assign(socket, :error, "Merchant not found")

      merchant ->
        page = socket.assigns.page
        status_filter = socket.assigns.status_filter
        search = socket.assigns.search
        offset = (page - 1) * @per_page

        opts = [limit: @per_page, offset: offset]
        opts = if status_filter, do: Keyword.put(opts, :status, status_filter), else: opts
        opts = if search != "", do: Keyword.put(opts, :search, search), else: opts

        payments = MerchantConsole.list_recent_payments(merchant_id, opts)

        count_opts = []
        count_opts = if status_filter, do: Keyword.put(count_opts, :status, status_filter), else: count_opts
        count_opts = if search != "", do: Keyword.put(count_opts, :search, search), else: count_opts
        total_count = MerchantConsole.count_payments(merchant_id, count_opts)

        socket
        |> assign(:merchant, merchant)
        |> assign(:payments, payments)
        |> assign(:total_count, total_count)
        |> assign(:loading, false)
    end
  end

  # Event Handlers

  @impl true
  def handle_event("filter_status", %{"status" => status}, socket) do
    status_filter = parse_status(status)

    socket =
      socket
      |> assign(:status_filter, status_filter)
      |> assign(:page, 1)
      |> do_load_data()

    {:noreply, socket}
  end

  def handle_event("goto_page", %{"page" => page_str}, socket) do
    page = String.to_integer(page_str)
    merchant_id = socket.assigns.merchant_id
    status_filter = socket.assigns.status_filter

    {:noreply,
     push_patch(socket,
       to: build_url(merchant_id, page, status_filter)
     )}
  end

  def handle_event("prev_page", _params, socket) do
    page = max(1, socket.assigns.page - 1)
    merchant_id = socket.assigns.merchant_id
    status_filter = socket.assigns.status_filter

    {:noreply,
     push_patch(socket,
       to: build_url(merchant_id, page, status_filter)
     )}
  end

  def handle_event("next_page", _params, socket) do
    total_pages = ceil(socket.assigns.total_count / @per_page)
    page = min(total_pages, socket.assigns.page + 1)
    merchant_id = socket.assigns.merchant_id
    status_filter = socket.assigns.status_filter

    {:noreply,
     push_patch(socket,
       to: build_url(merchant_id, page, status_filter)
     )}
  end

  def handle_event("back_to_dashboard", _params, socket) do
    merchant_id = socket.assigns.merchant_id
    {:noreply, push_navigate(socket, to: ~p"/merchant/dashboard/#{merchant_id}")}
  end

  def handle_event("search", %{"search" => search_term}, socket) do
    socket =
      socket
      |> assign(:search, search_term)
      |> assign(:page, 1)
      |> do_load_data()

    {:noreply, socket}
  end

  def handle_event("clear_search", _params, socket) do
    socket =
      socket
      |> assign(:search, "")
      |> assign(:page, 1)
      |> do_load_data()

    {:noreply, socket}
  end

  def handle_event("show_details", %{"id" => payment_id}, socket) do
    selected_payment = Enum.find(socket.assigns.payments, &(&1.id == payment_id))

    {:noreply,
     socket
     |> assign(:selected_payment, selected_payment)
     |> assign(:show_details, true)}
  end

  def handle_event("close_details", _params, socket) do
    {:noreply,
     socket
     |> assign(:selected_payment, nil)
     |> assign(:show_details, false)}
  end

  # Private Helpers

  defp parse_page(nil), do: 1
  defp parse_page(page) when is_binary(page) do
    case Integer.parse(page) do
      {p, _} when p > 0 -> p
      _ -> 1
    end
  end
  defp parse_page(_), do: 1

  defp parse_status(nil), do: nil
  defp parse_status("all"), do: nil
  defp parse_status("pending"), do: :pending
  defp parse_status("completed"), do: :completed
  defp parse_status("failed"), do: :failed
  defp parse_status(_), do: nil

  defp build_url(merchant_id, page, status_filter) do
    base = "/merchant/transactions/#{merchant_id}"
    params = []
    params = if page > 1, do: [{"page", page} | params], else: params
    params = if status_filter, do: [{"status", Atom.to_string(status_filter)} | params], else: params

    if params == [] do
      base
    else
      base <> "?" <> URI.encode_query(params)
    end
  end

  defp total_pages(total_count), do: max(1, ceil(total_count / @per_page))

  @impl true
  def render(assigns) do
    ~H"""
    <MerchantLayout.console
      merchant={@merchant}
      merchant_id={@merchant_id}
      active_page={:transactions}
    >
      <:page_title>Transaction History</:page_title>
      <:subtitle>
        {if @total_count == 1, do: "1 transaction", else: "#{@total_count} transactions"}
        {if @status_filter, do: " • #{@status_filter}", else: ""}
      </:subtitle>
      <:actions>
        <%!-- Status Filter --%>
        <div class="flex items-center gap-2 bg-base-200 rounded-xl p-1 flex-wrap">
          <button
            phx-click="filter_status"
            phx-value-status="all"
            class={"px-4 py-2 text-sm font-medium rounded-lg transition-colors " <> if(@status_filter == nil, do: "bg-primary text-primary-content", else: "text-base-content/60 hover:bg-base-300")}
          >
            All Status
          </button>
          <button
            phx-click="filter_status"
            phx-value-status="pending"
            class={"px-4 py-2 text-sm font-medium rounded-lg transition-colors " <> if(@status_filter == :pending, do: "bg-warning text-warning-content", else: "text-base-content/60 hover:bg-base-300")}
          >
            Pending
          </button>
          <button
            phx-click="filter_status"
            phx-value-status="completed"
            class={"px-4 py-2 text-sm font-medium rounded-lg transition-colors " <> if(@status_filter == :completed, do: "bg-success text-success-content", else: "text-base-content/60 hover:bg-base-300")}
          >
            Completed
          </button>
          <button
            phx-click="filter_status"
            phx-value-status="failed"
            class={"px-4 py-2 text-sm font-medium rounded-lg transition-colors " <> if(@status_filter == :failed, do: "bg-error text-error-content", else: "text-base-content/60 hover:bg-base-300")}
          >
            Failed
          </button>
        </div>
      </:actions>
      <:content>
      <%!-- Page Description & Search --%>
      <div class="mb-6">
        <p class="text-base-content/60 mb-4">View and manage all payment transactions</p>

        <div class="flex flex-col sm:flex-row sm:items-center gap-3 sm:gap-4">
          <form id="search-form" phx-submit="search" class="flex-1 w-full sm:max-w-md">
            <div class="relative">
              <input
                type="text"
                name="search"
                value={@search}
                placeholder="Search by reference or phone..."
                class="w-full pl-10 pr-4 py-2 bg-base-200 border border-base-content/10 rounded-xl text-sm focus:outline-none focus:ring-2 focus:ring-primary/50"
              />
              <svg class="absolute left-3 top-1/2 -translate-y-1/2 w-4 h-4 text-base-content/40" fill="none" viewBox="0 0 24 24" stroke="currentColor">
                <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M21 21l-6-6m2-5a7 7 0 11-14 0 7 7 0 0114 0z" />
              </svg>
            </div>
          </form>
          <%= if @search != "" do %>
            <button
              phx-click="clear_search"
              class="px-4 py-2 text-sm font-medium text-base-content/60 hover:text-base-content bg-base-200 hover:bg-base-300 rounded-xl transition-colors"
            >
              Clear
            </button>
          <% end %>
        </div>
      </div>

      <%!-- Transactions Table --%>
      <div class="bg-base-100 rounded-2xl border border-base-content/10 shadow-sm">
        <div class="overflow-x-auto">
          <table class="w-full">
            <thead>
              <tr class="border-b border-base-content/10">
                <th class="text-left text-sm font-medium text-base-content/50 py-4 px-4 sm:px-6">Customer</th>
                <th class="hidden sm:table-cell text-left text-sm font-medium text-base-content/50 py-4 px-4">Reference</th>
                <th class="hidden md:table-cell text-left text-sm font-medium text-base-content/50 py-4 px-4">Date & Time</th>
                <th class="text-right text-sm font-medium text-base-content/50 py-4 px-4">Amount</th>
                <th class="text-right text-sm font-medium text-base-content/50 py-4 px-4 sm:px-6">Status</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-base-content/10">
              <%= if @loading do %>
                <tr :for={_ <- 1..5}>
                  <td colspan="5" class="py-4 px-6">
                    <div class="h-4 bg-base-200 rounded animate-pulse"></div>
                  </td>
                </tr>
              <% else %>
                <tr :for={payment <- @payments} phx-click="show_details" phx-value-id={payment.id} class="hover:bg-base-200/50 transition-colors cursor-pointer">
                  <td class="py-4 px-4 sm:px-6">
                    <div class="flex items-center gap-3">
                      <div class={status_avatar_class(payment.status)}>
                        {String.slice(payment.customer_phone || "U", -2, 2)}
                      </div>
                      <div>
                        <p class="text-sm font-medium text-base-content">{mask_phone(payment.customer_phone)}</p>
                        <p class="text-xs text-base-content/50">Mobile Money</p>
                      </div>
                    </div>
                  </td>
                  <td class="hidden sm:table-cell py-4 px-4">
                    <span class="text-xs font-mono text-base-content/70 bg-base-200 px-2 py-1 rounded">
                      {payment.reference}
                    </span>
                  </td>
                  <td class="hidden md:table-cell py-4 px-4">
                    <div>
                      <p class="text-sm text-base-content">{Calendar.strftime(payment.inserted_at, "%d %b %Y")}</p>
                      <p class="text-xs text-base-content/50">{Calendar.strftime(payment.inserted_at, "%H:%M:%S")}</p>
                    </div>
                  </td>
                  <td class="text-right py-4 px-4">
                    <span class="text-sm font-bold text-base-content font-mono">GH₵ {format_delimited(payment.amount)}</span>
                  </td>
                  <td class="text-right py-4 px-4 sm:px-6">
                    <span class={status_badge_class(payment.status)}>
                      {status_text(payment.status)}
                    </span>
                  </td>
                </tr>
                <tr :if={@payments == []}>
                  <td colspan="5" class="py-16 text-center">
                    <div class="flex flex-col items-center gap-4">
                      <div class="w-16 h-16 bg-primary/10 rounded-2xl flex items-center justify-center">
                        <svg class="w-8 h-8 text-primary" fill="none" viewBox="0 0 24 24" stroke="currentColor">
                          <path stroke-linecap="round" stroke-linejoin="round" stroke-width="1.5" d="M9 12h6m-6 4h6m2 5H7a2 2 0 01-2-2V5a2 2 0 012-2h5.586a1 1 0 01.707.293l5.414 5.414a1 1 0 01.293.707V19a2 2 0 01-2 2z" />
                        </svg>
                      </div>
                      <div>
                        <p class="text-base-content/70 font-medium">No transactions found</p>
                        <p class="text-base-content/50 text-sm">
                          {if @status_filter, do: "Try changing the filter", else: "Transactions will appear here"}
                        </p>
                      </div>
                    </div>
                  </td>
                </tr>
              <% end %>
            </tbody>
          </table>
        </div>

        <%!-- Pagination --%>
        <%= if @total_count > @per_page do %>
          <div class="flex flex-col sm:flex-row items-center justify-between gap-4 pt-6 mt-6 mx-6 pb-6 border-t border-base-content/10">
            <p class="text-sm text-base-content/50 text-center sm:text-left">
              Showing {(@page - 1) * @per_page + 1} to {min(@page * @per_page, @total_count)} of {@total_count}
            </p>
            <div class="flex items-center gap-1 sm:gap-2 flex-wrap justify-center">
              <button
                phx-click="prev_page"
                disabled={@page == 1}
                class="px-3 sm:px-4 py-2 rounded-xl bg-base-200 hover:bg-base-300 flex items-center gap-1 sm:gap-2 transition-colors disabled:opacity-50 disabled:cursor-not-allowed text-sm font-medium text-base-content/70"
              >
                <svg class="w-4 h-4" fill="none" viewBox="0 0 24 24" stroke="currentColor">
                  <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M15 19l-7-7 7-7" />
                </svg>
                <span class="hidden sm:inline">Previous</span>
              </button>

              <%= for page_num <- pagination_range(@page, total_pages(@total_count)) do %>
                <%= if page_num == :ellipsis do %>
                  <span class="px-2 text-base-content/50">...</span>
                <% else %>
                  <button
                    phx-click="goto_page"
                    phx-value-page={page_num}
                    class={"w-8 h-8 sm:w-10 sm:h-10 rounded-lg sm:rounded-xl flex items-center justify-center text-sm sm:text-base font-medium transition-colors " <>
                      if(@page == page_num, do: "bg-primary text-primary-content", else: "bg-base-200 text-base-content/70 hover:bg-base-300")}
                  >
                    {page_num}
                  </button>
                <% end %>
              <% end %>

              <button
                phx-click="next_page"
                disabled={@page >= total_pages(@total_count)}
                class="px-3 sm:px-4 py-2 rounded-xl bg-base-200 hover:bg-base-300 flex items-center gap-1 sm:gap-2 transition-colors disabled:opacity-50 disabled:cursor-not-allowed text-sm font-medium text-base-content/70"
              >
                <span class="hidden sm:inline">Next</span>
                <svg class="w-4 h-4" fill="none" viewBox="0 0 24 24" stroke="currentColor">
                  <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M9 5l7 7-7 7" />
                </svg>
              </button>
            </div>
          </div>
        <% end %>
      </div>

      <%= if @show_details && @selected_payment do %>
        <!-- Transaction Details Modal -->
        <div class="fixed inset-0 z-50 overflow-y-auto" aria-labelledby="modal-title" role="dialog" aria-modal="true">
          <!-- Backdrop - solid dark overlay -->
          <div
            class="fixed inset-0 bg-black/70 transition-opacity duration-300"
            phx-click="close_details"
          ></div>

          <!-- Modal panel with solid background -->
          <div class="flex min-h-full items-center justify-center p-4">
            <div class="relative transform overflow-hidden rounded-3xl w-full max-w-lg
                        bg-base-100 shadow-2xl
                        animate-[slideUp_0.3s_ease-out]
                        border border-base-content/20">

              <!-- Decorative gradient header bar -->
              <div class="h-1.5 bg-gradient-to-r from-[#7C3AED] via-[#00D9A5] to-[#7C3AED]"></div>

              <!-- Modal header -->
              <div class="px-8 pt-6 pb-5">
                <div class="flex items-center justify-between">
                  <div class="flex items-center gap-3">
                    <!-- Transaction icon -->
                    <div class="p-2.5 rounded-xl bg-gradient-to-br from-[#7C3AED]/20 to-[#00D9A5]/20 border border-[#7C3AED]/20">
                      <svg class="w-5 h-5 text-[#7C3AED]" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2">
                        <path stroke-linecap="round" stroke-linejoin="round" d="M9 5H7a2 2 0 00-2 2v12a2 2 0 002 2h10a2 2 0 002-2V7a2 2 0 00-2-2h-2M9 5a2 2 0 002 2h2a2 2 0 002-2M9 5a2 2 0 012-2h2a2 2 0 012 2" />
                      </svg>
                    </div>
                    <h3 class="text-lg font-semibold text-base-content" id="modal-title">
                      Transaction Details
                    </h3>
                  </div>
                  <button
                    phx-click="close_details"
                    class="p-2 rounded-xl text-base-content/50 hover:text-base-content hover:bg-base-content/5
                           transition-all duration-200 tap-scale"
                  >
                    <svg class="w-5 h-5" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2">
                      <path stroke-linecap="round" stroke-linejoin="round" d="M6 18L18 6M6 6l12 12" />
                    </svg>
                  </button>
                </div>
              </div>

              <!-- Amount hero section -->
              <div class="px-8 py-8 text-center border-y border-base-content/5 bg-gradient-to-b from-base-content/[0.02] to-transparent">
                <p class="text-sm font-medium text-base-content/50 uppercase tracking-wider mb-3">Amount</p>
                <p class="text-4xl font-bold bg-gradient-to-r from-[#7C3AED] to-[#00D9A5] bg-clip-text text-transparent">
                  GH₵ {format_delimited(@selected_payment.amount)}
                </p>
                <div class="mt-3">
                  <span class={"inline-flex items-center gap-1.5 px-3 py-1.5 rounded-full text-xs font-medium " <> modal_status_class(@selected_payment.status)}>
                    {modal_status_icon(@selected_payment.status)}
                    {status_text(@selected_payment.status)}
                  </span>
                </div>
              </div>

              <!-- Details grid -->
              <div class="px-8 py-6 space-y-4">
                <!-- Reference -->
                <div class="flex items-center justify-between p-4 rounded-xl bg-base-content/[0.03] hover:bg-base-content/[0.05] transition-colors">
                  <div class="flex items-center gap-3">
                    <div class="p-2 rounded-lg bg-base-content/5">
                      <svg class="w-4 h-4 text-base-content/40" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2">
                        <path stroke-linecap="round" stroke-linejoin="round" d="M7 20l4-16m2 16l4-16M6 9h14M4 15h14" />
                      </svg>
                    </div>
                    <span class="text-sm text-base-content/60">Reference</span>
                  </div>
                  <span class="text-sm font-mono font-medium text-base-content">{@selected_payment.reference}</span>
                </div>

                <!-- Customer -->
                <div class="flex items-center justify-between p-4 rounded-xl bg-base-content/[0.03] hover:bg-base-content/[0.05] transition-colors">
                  <div class="flex items-center gap-3">
                    <div class="p-2 rounded-lg bg-base-content/5">
                      <svg class="w-4 h-4 text-base-content/40" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2">
                        <path stroke-linecap="round" stroke-linejoin="round" d="M16 7a4 4 0 11-8 0 4 4 0 018 0zM12 14a7 7 0 00-7 7h14a7 7 0 00-7-7z" />
                      </svg>
                    </div>
                    <span class="text-sm text-base-content/60">Customer</span>
                  </div>
                  <span class="text-sm font-medium text-base-content">{mask_phone(@selected_payment.customer_phone)}</span>
                </div>

                <!-- Date/Time -->
                <div class="flex items-center justify-between p-4 rounded-xl bg-base-content/[0.03] hover:bg-base-content/[0.05] transition-colors">
                  <div class="flex items-center gap-3">
                    <div class="p-2 rounded-lg bg-base-content/5">
                      <svg class="w-4 h-4 text-base-content/40" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2">
                        <path stroke-linecap="round" stroke-linejoin="round" d="M12 8v4l3 3m6-3a9 9 0 11-18 0 9 9 0 0118 0z" />
                      </svg>
                    </div>
                    <span class="text-sm text-base-content/60">Date & Time</span>
                  </div>
                  <span class="text-sm font-medium text-base-content">
                    {Calendar.strftime(@selected_payment.inserted_at, "%b %d, %Y · %H:%M")}
                  </span>
                </div>

                <!-- Terminal ID (if available) -->
                <%= if @selected_payment.terminal_id do %>
                  <div class="flex items-center justify-between p-4 rounded-xl bg-base-content/[0.03] hover:bg-base-content/[0.05] transition-colors">
                    <div class="flex items-center gap-3">
                      <div class="p-2.5 rounded-lg bg-base-content/5">
                        <svg class="w-4 h-4 text-base-content/40" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2">
                          <path stroke-linecap="round" stroke-linejoin="round" d="M9 3v2m6-2v2M9 19v2m6-2v2M5 9H3m2 6H3m18-6h-2m2 6h-2M7 19h10a2 2 0 002-2V7a2 2 0 00-2-2H7a2 2 0 00-2 2v10a2 2 0 002 2zM9 9h6v6H9V9z" />
                        </svg>
                      </div>
                      <span class="text-sm text-base-content/60">Terminal</span>
                    </div>
                    <span class="text-xs font-mono font-medium text-base-content/70 bg-base-content/5 px-2.5 py-1.5 rounded-lg">
                      {String.slice(@selected_payment.terminal_id, 0..7)}
                    </span>
                  </div>
                <% end %>

                <!-- Error message (if failed) -->
                <%= if @selected_payment.status == :failed && @selected_payment.error_message do %>
                  <div class="mt-2 p-4 rounded-xl bg-error/10 border border-error/20 flex items-start gap-3">
                    <div class="p-1.5 rounded-lg bg-error/20">
                      <svg class="w-4 h-4 text-error" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2">
                        <path stroke-linecap="round" stroke-linejoin="round" d="M12 9v2m0 4h.01m-6.938 4h13.856c1.54 0 2.502-1.667 1.732-3L13.732 4c-.77-1.333-2.694-1.333-3.464 0L3.34 16c-.77 1.333.192 3 1.732 3z" />
                      </svg>
                    </div>
                    <div>
                      <p class="text-xs font-medium text-error/80 mb-0.5">Transaction Failed</p>
                      <p class="text-sm text-error">{@selected_payment.error_message}</p>
                    </div>
                  </div>
                <% end %>
              </div>

              <!-- Footer with close button -->
              <div class="px-8 py-5 border-t border-base-content/5">
                <button
                  phx-click="close_details"
                  class="w-full py-3 px-4 rounded-xl text-sm font-medium
                         bg-base-content/5 hover:bg-base-content/10
                         text-base-content/70 hover:text-base-content
                         transition-all duration-200 tap-scale"
                >
                  Close
                </button>
              </div>
            </div>
          </div>
        </div>
      <% end %>
      </:content>
    </MerchantLayout.console>
    """
  end

  # Helper Functions

  defp pagination_range(_current, total) when total <= 7 do
    1..total |> Enum.to_list()
  end

  defp pagination_range(current, total) do
    cond do
      current <= 3 ->
        [1, 2, 3, 4, :ellipsis, total]
      current >= total - 2 ->
        [1, :ellipsis, total - 3, total - 2, total - 1, total]
      true ->
        [1, :ellipsis, current - 1, current, current + 1, :ellipsis, total]
    end
  end

  # Status badge styling (theme-aware tokens)
  defp status_badge_class(:pending), do: "inline-flex px-2 py-0.5 rounded-full text-xs font-medium bg-warning/10 text-warning"
  defp status_badge_class(:completed), do: "inline-flex px-2 py-0.5 rounded-full text-xs font-medium bg-success/10 text-success"
  defp status_badge_class(:failed), do: "inline-flex px-2 py-0.5 rounded-full text-xs font-medium bg-error/10 text-error"
  defp status_badge_class(_), do: "inline-flex px-2 py-0.5 rounded-full text-xs font-medium bg-base-200 text-base-content/70"

  # Status avatar styling (theme-aware tokens)
  defp status_avatar_class(:completed), do: "w-10 h-10 rounded-xl bg-success/20 text-success flex items-center justify-center font-semibold text-sm"
  defp status_avatar_class(:pending), do: "w-10 h-10 rounded-xl bg-warning/20 text-warning flex items-center justify-center font-semibold text-sm"
  defp status_avatar_class(:failed), do: "w-10 h-10 rounded-xl bg-error/20 text-error flex items-center justify-center font-semibold text-sm"
  defp status_avatar_class(_), do: "w-10 h-10 rounded-xl bg-base-200 text-base-content/70 flex items-center justify-center font-semibold text-sm"

  # Status text formatting
  defp status_text(:pending), do: "Pending"
  defp status_text(:completed), do: "Completed"
  defp status_text(:failed), do: "Failed"
  defp status_text(status), do: to_string(status) |> String.capitalize()

  # Modal-specific status styling (more prominent for hero section)
  defp modal_status_class(:completed), do: "bg-success/20 text-success border border-success/30"
  defp modal_status_class(:pending), do: "bg-warning/20 text-warning border border-warning/30"
  defp modal_status_class(:failed), do: "bg-error/20 text-error border border-error/30"
  defp modal_status_class(_), do: "bg-base-content/10 text-base-content/70 border border-base-content/20"

  # Modal status icons
  defp modal_status_icon(:completed) do
    assigns = %{}
    ~H"""
    <svg class="w-3.5 h-3.5" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2.5">
      <path stroke-linecap="round" stroke-linejoin="round" d="M5 13l4 4L19 7" />
    </svg>
    """
  end
  defp modal_status_icon(:pending) do
    assigns = %{}
    ~H"""
    <svg class="w-3.5 h-3.5 animate-spin" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2">
      <path stroke-linecap="round" stroke-linejoin="round" d="M12 6v6l4 2m6-2a10 10 0 11-20 0 10 10 0 0120 0z" />
    </svg>
    """
  end
  defp modal_status_icon(:failed) do
    assigns = %{}
    ~H"""
    <svg class="w-3.5 h-3.5" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2.5">
      <path stroke-linecap="round" stroke-linejoin="round" d="M6 18L18 6M6 6l12 12" />
    </svg>
    """
  end
  defp modal_status_icon(_) do
    assigns = %{}
    ~H"""
    <svg class="w-3.5 h-3.5" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2">
      <path stroke-linecap="round" stroke-linejoin="round" d="M8.228 9c.549-1.165 2.03-2 3.772-2 2.21 0 4 1.343 4 3 0 1.4-1.278 2.575-3.006 2.907-.542.104-.994.54-.994 1.093m0 3h.01M21 12a9 9 0 11-18 0 9 9 0 0118 0z" />
    </svg>
    """
  end

  defp mask_phone(nil), do: "+233 *** ***"
  defp mask_phone(phone) do
    if String.length(phone) >= 10 do
      # Show first 7 chars + *** + last 2 chars: +233244***11
      "#{String.slice(phone, 0, 7)}***#{String.slice(phone, -2, 2)}"
    else
      phone
    end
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
end
