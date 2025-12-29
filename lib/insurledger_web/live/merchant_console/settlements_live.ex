defmodule InsurLedgerWeb.MerchantConsole.SettlementsLive do
  @moduledoc """
  LiveView for the merchant settlements page.

  Provides:
  - Settlement history with filtering
  - Settlement status tracking
  - Bank account information display
  - Settlement statistics
  """

  use InsurLedgerWeb, :live_view

  alias InsurLedger.{Settlements, Merchants}
  alias InsurLedgerWeb.MerchantLayout

  @per_page 20

  @impl true
  def mount(_params, session, socket) do
    merchant_id = session["merchant_id"]

    socket =
      socket
      |> assign(:page_title, "Settlements")
      |> assign(:merchant_id, merchant_id)
      |> assign(:merchant, nil)
      |> assign(:settlements, [])
      |> assign(:total_count, 0)
      |> assign(:page, 1)
      |> assign(:per_page, @per_page)
      |> assign(:status_filter, nil)
      |> assign(:stats, %{})
      |> assign(:loading, true)

    if connected?(socket) && merchant_id do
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

  defp do_load_data(socket) do
    merchant_id = socket.assigns.merchant_id

    case Merchants.get_merchant(merchant_id) do
      nil ->
        assign(socket, :error, "Merchant not found")

      merchant ->
        page = socket.assigns.page
        status_filter = socket.assigns.status_filter
        offset = (page - 1) * @per_page

        opts = [limit: @per_page, offset: offset]
        opts = if status_filter, do: Keyword.put(opts, :status, status_filter), else: opts

        settlements = Settlements.list_settlements(merchant_id, opts)
        total_count = length(Settlements.list_settlements(merchant_id, []))
        stats = Settlements.get_settlement_stats(merchant_id)

        socket
        |> assign(:merchant, merchant)
        |> assign(:settlements, settlements)
        |> assign(:total_count, total_count)
        |> assign(:stats, stats)
        |> assign(:loading, false)
    end
  end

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
  defp parse_status("processing"), do: :processing
  defp parse_status("completed"), do: :completed
  defp parse_status("failed"), do: :failed
  defp parse_status(_), do: nil

  defp build_url(merchant_id, page, status_filter) do
    base = "/merchant/settlements/#{merchant_id}"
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
      active_page={:settlements}
    >
      <:page_title>Settlements</:page_title>
      <:subtitle>
        {if @total_count == 1, do: "1 settlement", else: "#{@total_count} settlements"}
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
            All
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
            phx-value-status="processing"
            class={"px-4 py-2 text-sm font-medium rounded-lg transition-colors " <> if(@status_filter == :processing, do: "bg-info text-info-content", else: "text-base-content/60 hover:bg-base-300")}
          >
            Processing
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
        <%!-- Settlement Stats --%>
        <div class="grid grid-cols-2 lg:grid-cols-4 gap-4 mb-6">
          <div class="glass-card p-4 rounded-2xl">
            <p class="text-xs text-base-content/50 uppercase tracking-wide mb-1">Pending</p>
            <p class="text-xl font-bold text-warning">GH₵ {format_delimited(@stats[:pending_amount] || 0)}</p>
          </div>
          <div class="glass-card p-4 rounded-2xl">
            <p class="text-xs text-base-content/50 uppercase tracking-wide mb-1">Total Settled</p>
            <p class="text-xl font-bold text-success">GH₵ {format_delimited(@stats[:total_settled] || 0)}</p>
          </div>
          <div class="glass-card p-4 rounded-2xl">
            <p class="text-xs text-base-content/50 uppercase tracking-wide mb-1">Total Fees</p>
            <p class="text-xl font-bold text-base-content/70">GH₵ {format_delimited(@stats[:total_fees] || 0)}</p>
          </div>
          <div class="glass-card p-4 rounded-2xl">
            <p class="text-xs text-base-content/50 uppercase tracking-wide mb-1">Settlements</p>
            <p class="text-xl font-bold text-primary">{@stats[:total_count] || 0}</p>
          </div>
        </div>

        <%!-- Settlements Table --%>
        <div class="bg-base-100 rounded-2xl border border-base-content/10 shadow-sm">
          <div class="overflow-x-auto">
            <table class="w-full">
              <thead>
                <tr class="border-b border-base-content/10">
                  <th class="text-left text-sm font-medium text-base-content/50 py-4 px-4 sm:px-6">Settlement ID</th>
                  <th class="hidden sm:table-cell text-left text-sm font-medium text-base-content/50 py-4 px-4">Bank Account</th>
                  <th class="hidden md:table-cell text-left text-sm font-medium text-base-content/50 py-4 px-4">Payments</th>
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
                  <tr :for={settlement <- @settlements} class="hover:bg-base-200/50 transition-colors">
                    <td class="py-4 px-4 sm:px-6">
                      <div class="flex items-center gap-3">
                        <div class="w-10 h-10 rounded-xl bg-primary/20 text-primary flex items-center justify-center font-semibold text-sm">
                          <svg class="w-5 h-5" fill="none" viewBox="0 0 24 24" stroke="currentColor">
                            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M3 10h18M7 15h1m4 0h1m-7 4h12a3 3 0 003-3V8a3 3 0 00-3-3H6a3 3 0 00-3 3v8a3 3 0 003 3z" />
                          </svg>
                        </div>
                        <div>
                          <p class="text-sm font-mono text-base-content">{String.slice(settlement.id, 0..7)}...</p>
                          <p class="text-xs text-base-content/50">{Calendar.strftime(settlement.inserted_at, "%d %b %Y")}</p>
                        </div>
                      </div>
                    </td>
                    <td class="hidden sm:table-cell py-4 px-4">
                      <%= if settlement.bank_account do %>
                        <span class="text-sm text-base-content">
                          {settlement.bank_account.bank_name} - ****{String.slice(settlement.bank_account.account_number, -4, 4)}
                        </span>
                      <% else %>
                        <span class="text-sm text-base-content/50">-</span>
                      <% end %>
                    </td>
                    <td class="hidden md:table-cell py-4 px-4">
                      <span class="text-sm text-base-content">{settlement.payment_count} payments</span>
                    </td>
                    <td class="text-right py-4 px-4">
                      <div>
                        <p class="text-sm font-bold text-base-content font-mono">GH₵ {format_delimited(settlement.amount)}</p>
                        <p class="text-xs text-base-content/50">Gross: GH₵ {format_delimited(settlement.gross_amount)}</p>
                      </div>
                    </td>
                    <td class="text-right py-4 px-4 sm:px-6">
                      <span class={status_badge_class(settlement.status)}>
                        {status_text(settlement.status)}
                      </span>
                    </td>
                  </tr>
                  <tr :if={@settlements == []}>
                    <td colspan="5" class="py-16 text-center">
                      <div class="flex flex-col items-center gap-4">
                        <div class="w-16 h-16 bg-primary/10 rounded-2xl flex items-center justify-center">
                          <svg class="w-8 h-8 text-primary" fill="none" viewBox="0 0 24 24" stroke="currentColor">
                            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="1.5" d="M3 10h18M7 15h1m4 0h1m-7 4h12a3 3 0 003-3V8a3 3 0 00-3-3H6a3 3 0 00-3 3v8a3 3 0 003 3z" />
                          </svg>
                        </div>
                        <div>
                          <p class="text-base-content/70 font-medium">No settlements yet</p>
                          <p class="text-base-content/50 text-sm">
                            Settlements will appear here once you have completed payments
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

  # Status badge styling
  defp status_badge_class(:pending), do: "inline-flex px-2 py-0.5 rounded-full text-xs font-medium bg-warning/10 text-warning"
  defp status_badge_class(:processing), do: "inline-flex px-2 py-0.5 rounded-full text-xs font-medium bg-info/10 text-info"
  defp status_badge_class(:completed), do: "inline-flex px-2 py-0.5 rounded-full text-xs font-medium bg-success/10 text-success"
  defp status_badge_class(:failed), do: "inline-flex px-2 py-0.5 rounded-full text-xs font-medium bg-error/10 text-error"
  defp status_badge_class(_), do: "inline-flex px-2 py-0.5 rounded-full text-xs font-medium bg-base-200 text-base-content/70"

  # Status text formatting
  defp status_text(:pending), do: "Pending"
  defp status_text(:processing), do: "Processing"
  defp status_text(:completed), do: "Completed"
  defp status_text(:failed), do: "Failed"
  defp status_text(status), do: to_string(status) |> String.capitalize()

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
