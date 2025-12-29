defmodule InsurLedgerWeb.BrokerConsole.CommissionsLive do
  @moduledoc """
  LiveView for broker commission history and management.

  Features:
  - Commission summary stats (pending, credited, settled, total)
  - Filtering by status and date range
  - Paginated commission list with policy details
  - Real-time updates via PubSub
  - CSV export capability
  """

  use InsurLedgerWeb, :live_view

  alias InsurLedger.BrokerConsole
  alias InsurLedger.Insurance.{Brokers, Commissions}
  alias InsurLedgerWeb.BrokerLayout

  @per_page 20

  # ============================================================================
  # Lifecycle
  # ============================================================================

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> assign(:loading, true)
      |> assign(:broker, nil)
      |> assign(:totals, nil)
      |> assign(:commissions, [])
      |> assign(:page, 1)
      |> assign(:total_count, 0)
      |> assign(:status_filter, nil)
      |> assign(:start_date, nil)
      |> assign(:end_date, nil)
      |> assign(:show_filters, false)

    {:ok, socket}
  end

  @impl true
  def handle_params(%{"broker_id" => broker_id}, _uri, socket) do
    if connected?(socket) do
      BrokerConsole.subscribe(broker_id, :commissions)
      send(self(), {:load_data, broker_id})
    end

    {:noreply, assign(socket, :broker_id, broker_id)}
  end

  # ============================================================================
  # Event Handlers
  # ============================================================================

  @impl true
  def handle_info({:load_data, broker_id}, socket) do
    case load_commission_data(broker_id, socket.assigns) do
      {:ok, data} ->
        {:noreply,
         socket
         |> assign(:loading, false)
         |> assign(:broker, data.broker)
         |> assign(:totals, data.totals)
         |> assign(:commissions, data.commissions)
         |> assign(:total_count, data.total_count)}

      {:error, :broker_not_found} ->
        {:noreply,
         socket
         |> assign(:loading, false)
         |> put_flash(:error, "Broker not found")}
    end
  end

  def handle_info({:new_commission, _commission}, socket) do
    # Refresh data on new commission
    send(self(), {:load_data, socket.assigns.broker_id})
    {:noreply, socket}
  end

  def handle_info({:commission_updated, _commission}, socket) do
    send(self(), {:load_data, socket.assigns.broker_id})
    {:noreply, socket}
  end

  @impl true
  def handle_event("toggle_filters", _params, socket) do
    {:noreply, assign(socket, :show_filters, !socket.assigns.show_filters)}
  end

  def handle_event("filter", params, socket) do
    status_filter = parse_status_filter(params["status"])
    start_date = parse_date(params["start_date"])
    end_date = parse_date(params["end_date"])

    socket =
      socket
      |> assign(:status_filter, status_filter)
      |> assign(:start_date, start_date)
      |> assign(:end_date, end_date)
      |> assign(:page, 1)
      |> assign(:loading, true)

    send(self(), {:load_data, socket.assigns.broker_id})
    {:noreply, socket}
  end

  def handle_event("clear_filters", _params, socket) do
    socket =
      socket
      |> assign(:status_filter, nil)
      |> assign(:start_date, nil)
      |> assign(:end_date, nil)
      |> assign(:page, 1)
      |> assign(:loading, true)

    send(self(), {:load_data, socket.assigns.broker_id})
    {:noreply, socket}
  end

  def handle_event("next_page", _params, socket) do
    max_page = ceil(socket.assigns.total_count / @per_page)
    new_page = min(socket.assigns.page + 1, max_page)

    socket =
      socket
      |> assign(:page, new_page)
      |> assign(:loading, true)

    send(self(), {:load_data, socket.assigns.broker_id})
    {:noreply, socket}
  end

  def handle_event("prev_page", _params, socket) do
    new_page = max(socket.assigns.page - 1, 1)

    socket =
      socket
      |> assign(:page, new_page)
      |> assign(:loading, true)

    send(self(), {:load_data, socket.assigns.broker_id})
    {:noreply, socket}
  end

  def handle_event("go_to_page", %{"page" => page_str}, socket) do
    max_page = max(ceil(socket.assigns.total_count / @per_page), 1)

    new_page =
      case Integer.parse(page_str) do
        {page, _} -> min(max(page, 1), max_page)
        :error -> socket.assigns.page
      end

    socket =
      socket
      |> assign(:page, new_page)
      |> assign(:loading, true)

    send(self(), {:load_data, socket.assigns.broker_id})
    {:noreply, socket}
  end

  # ============================================================================
  # Render
  # ============================================================================

  @impl true
  def render(assigns) do
    ~H"""
    <BrokerLayout.console
      broker={@broker}
      broker_id={@broker_id}
      active_page={:commissions}
    >
      <:page_title>Commissions</:page_title>
      <:subtitle>Track your commission earnings and settlements</:subtitle>

      <:actions>
        <button
          phx-click="toggle_filters"
          class="btn btn-outline btn-sm gap-2"
        >
          <svg
            xmlns="http://www.w3.org/2000/svg"
            class="h-4 w-4"
            fill="none"
            viewBox="0 0 24 24"
            stroke="currentColor"
          >
            <path
              stroke-linecap="round"
              stroke-linejoin="round"
              stroke-width="2"
              d="M3 4a1 1 0 011-1h16a1 1 0 011 1v2.586a1 1 0 01-.293.707l-6.414 6.414a1 1 0 00-.293.707V17l-4 4v-6.586a1 1 0 00-.293-.707L3.293 7.293A1 1 0 013 6.586V4z"
            />
          </svg>
          Filters
          <%= if has_active_filters?(assigns) do %>
            <span class="badge badge-primary badge-xs">Active</span>
          <% end %>
        </button>
      </:actions>

      <:content>
        <%= if @loading do %>
          <.loading_skeleton />
        <% else %>
          <div class="space-y-6">
            <!-- Summary Stats -->
            <.stats_grid totals={@totals} />

            <!-- Filter Panel -->
            <%= if @show_filters do %>
              <.filter_panel
                status_filter={@status_filter}
                start_date={@start_date}
                end_date={@end_date}
              />
            <% end %>

            <!-- Active Filters -->
            <%= if has_active_filters?(assigns) do %>
              <.active_filters_bar
                status_filter={@status_filter}
                start_date={@start_date}
                end_date={@end_date}
              />
            <% end %>

            <!-- Commission List -->
            <.commission_table
              commissions={@commissions}
              page={@page}
              total_count={@total_count}
              per_page={@per_page}
            />
          </div>
        <% end %>
      </:content>
    </BrokerLayout.console>
    """
  end

  # ============================================================================
  # Components
  # ============================================================================

  defp stats_grid(assigns) do
    ~H"""
    <div class="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-4 gap-4">
      <div class="stat bg-base-100 rounded-box shadow">
        <div class="stat-figure text-warning">
          <svg
            xmlns="http://www.w3.org/2000/svg"
            class="h-8 w-8"
            fill="none"
            viewBox="0 0 24 24"
            stroke="currentColor"
          >
            <path
              stroke-linecap="round"
              stroke-linejoin="round"
              stroke-width="2"
              d="M12 8v4l3 3m6-3a9 9 0 11-18 0 9 9 0 0118 0z"
            />
          </svg>
        </div>
        <div class="stat-title">Pending</div>
        <div class="stat-value text-warning text-2xl">
          <%= format_currency(@totals.pending, "GHS") %>
        </div>
        <div class="stat-desc">Awaiting credit</div>
      </div>

      <div class="stat bg-base-100 rounded-box shadow">
        <div class="stat-figure text-info">
          <svg
            xmlns="http://www.w3.org/2000/svg"
            class="h-8 w-8"
            fill="none"
            viewBox="0 0 24 24"
            stroke="currentColor"
          >
            <path
              stroke-linecap="round"
              stroke-linejoin="round"
              stroke-width="2"
              d="M9 12l2 2 4-4m6 2a9 9 0 11-18 0 9 9 0 0118 0z"
            />
          </svg>
        </div>
        <div class="stat-title">Credited</div>
        <div class="stat-value text-info text-2xl">
          <%= format_currency(@totals.credited, "GHS") %>
        </div>
        <div class="stat-desc">In commission balance</div>
      </div>

      <div class="stat bg-base-100 rounded-box shadow">
        <div class="stat-figure text-success">
          <svg
            xmlns="http://www.w3.org/2000/svg"
            class="h-8 w-8"
            fill="none"
            viewBox="0 0 24 24"
            stroke="currentColor"
          >
            <path
              stroke-linecap="round"
              stroke-linejoin="round"
              stroke-width="2"
              d="M17 9V7a2 2 0 00-2-2H5a2 2 0 00-2 2v6a2 2 0 002 2h2m2 4h10a2 2 0 002-2v-6a2 2 0 00-2-2H9a2 2 0 00-2 2v6a2 2 0 002 2zm7-5a2 2 0 11-4 0 2 2 0 014 0z"
            />
          </svg>
        </div>
        <div class="stat-title">Settled</div>
        <div class="stat-value text-success text-2xl">
          <%= format_currency(@totals.settled, "GHS") %>
        </div>
        <div class="stat-desc">Paid to bank</div>
      </div>

      <div class="stat bg-base-100 rounded-box shadow">
        <div class="stat-figure text-primary">
          <svg
            xmlns="http://www.w3.org/2000/svg"
            class="h-8 w-8"
            fill="none"
            viewBox="0 0 24 24"
            stroke="currentColor"
          >
            <path
              stroke-linecap="round"
              stroke-linejoin="round"
              stroke-width="2"
              d="M12 8c-1.657 0-3 .895-3 2s1.343 2 3 2 3 .895 3 2-1.343 2-3 2m0-8c1.11 0 2.08.402 2.599 1M12 8V7m0 1v8m0 0v1m0-1c-1.11 0-2.08-.402-2.599-1M21 12a9 9 0 11-18 0 9 9 0 0118 0z"
            />
          </svg>
        </div>
        <div class="stat-title">Total Earned</div>
        <div class="stat-value text-primary text-2xl">
          <%= format_currency(@totals.total_earned, "GHS") %>
        </div>
        <div class="stat-desc">All-time earnings</div>
      </div>
    </div>
    """
  end

  defp filter_panel(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow">
      <div class="card-body">
        <h3 class="card-title text-lg">Filter Commissions</h3>
        <form phx-submit="filter" class="grid grid-cols-1 md:grid-cols-4 gap-4">
          <div class="form-control">
            <label class="label">
              <span class="label-text">Status</span>
            </label>
            <select name="status" class="select select-bordered w-full">
              <option value="" selected={@status_filter == nil}>All Statuses</option>
              <option value="pending" selected={@status_filter == :pending}>Pending</option>
              <option value="credited" selected={@status_filter == :credited}>Credited</option>
              <option value="settled" selected={@status_filter == :settled}>Settled</option>
              <option value="reversed" selected={@status_filter == :reversed}>Reversed</option>
            </select>
          </div>

          <div class="form-control">
            <label class="label">
              <span class="label-text">Start Date</span>
            </label>
            <input
              type="date"
              name="start_date"
              value={format_date_input(@start_date)}
              class="input input-bordered w-full"
            />
          </div>

          <div class="form-control">
            <label class="label">
              <span class="label-text">End Date</span>
            </label>
            <input
              type="date"
              name="end_date"
              value={format_date_input(@end_date)}
              class="input input-bordered w-full"
            />
          </div>

          <div class="form-control justify-end">
            <label class="label invisible">
              <span class="label-text">Actions</span>
            </label>
            <div class="flex gap-2">
              <button type="submit" class="btn btn-primary flex-1">Apply</button>
              <button type="button" phx-click="clear_filters" class="btn btn-ghost">
                Clear
              </button>
            </div>
          </div>
        </form>
      </div>
    </div>
    """
  end

  defp active_filters_bar(assigns) do
    ~H"""
    <div class="flex items-center gap-2 flex-wrap">
      <span class="text-sm text-base-content/60">Active filters:</span>

      <%= if @status_filter do %>
        <div class="badge badge-outline gap-1">
          Status: <%= format_status(@status_filter) %>
          <button
            phx-click="filter"
            phx-value-status=""
            phx-value-start_date={format_date_input(@start_date)}
            phx-value-end_date={format_date_input(@end_date)}
            class="btn btn-ghost btn-xs px-0"
          >
            ×
          </button>
        </div>
      <% end %>

      <%= if @start_date do %>
        <div class="badge badge-outline gap-1">
          From: <%= Calendar.strftime(@start_date, "%b %d, %Y") %>
          <button
            phx-click="filter"
            phx-value-status={@status_filter && Atom.to_string(@status_filter)}
            phx-value-start_date=""
            phx-value-end_date={format_date_input(@end_date)}
            class="btn btn-ghost btn-xs px-0"
          >
            ×
          </button>
        </div>
      <% end %>

      <%= if @end_date do %>
        <div class="badge badge-outline gap-1">
          To: <%= Calendar.strftime(@end_date, "%b %d, %Y") %>
          <button
            phx-click="filter"
            phx-value-status={@status_filter && Atom.to_string(@status_filter)}
            phx-value-start_date={format_date_input(@start_date)}
            phx-value-end_date=""
            class="btn btn-ghost btn-xs px-0"
          >
            ×
          </button>
        </div>
      <% end %>

      <button phx-click="clear_filters" class="btn btn-ghost btn-xs">Clear all</button>
    </div>
    """
  end

  defp commission_table(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow">
      <div class="card-body">
        <div class="flex items-center justify-between mb-4">
          <h3 class="card-title text-lg">Commission History</h3>
          <span class="text-sm text-base-content/60">
            <%= @total_count %> total commissions
          </span>
        </div>

        <%= if Enum.empty?(@commissions) do %>
          <.empty_state />
        <% else %>
          <div class="overflow-x-auto">
            <table class="table table-zebra">
              <thead>
                <tr>
                  <th>Date</th>
                  <th>Policy</th>
                  <th>Type</th>
                  <th>Rate</th>
                  <th>Amount</th>
                  <th>Status</th>
                </tr>
              </thead>
              <tbody>
                <%= for commission <- @commissions do %>
                  <tr>
                    <td>
                      <div class="text-sm">
                        <%= Calendar.strftime(commission.inserted_at, "%b %d, %Y") %>
                      </div>
                      <div class="text-xs text-base-content/60">
                        <%= Calendar.strftime(commission.inserted_at, "%H:%M") %>
                      </div>
                    </td>
                    <td>
                      <%= if commission.policy do %>
                        <div class="text-sm font-medium">
                          <%= commission.policy.policy_number || "Draft" %>
                        </div>
                        <div class="text-xs text-base-content/60">
                          <%= format_policy_type(commission.policy.policy_type) %>
                        </div>
                      <% else %>
                        <span class="text-base-content/40">—</span>
                      <% end %>
                    </td>
                    <td>
                      <.recipient_badge type={commission.recipient_type} />
                    </td>
                    <td>
                      <span class="font-mono text-sm">
                        <%= Decimal.round(commission.rate, 2) %>%
                      </span>
                    </td>
                    <td>
                      <span class="font-semibold">
                        <%= format_currency(commission.amount, commission.currency) %>
                      </span>
                    </td>
                    <td>
                      <.status_badge status={commission.status} />
                    </td>
                  </tr>
                <% end %>
              </tbody>
            </table>
          </div>

          <!-- Pagination -->
          <.pagination page={@page} total_count={@total_count} per_page={@per_page} />
        <% end %>
      </div>
    </div>
    """
  end

  defp empty_state(assigns) do
    ~H"""
    <div class="text-center py-12">
      <svg
        xmlns="http://www.w3.org/2000/svg"
        class="h-16 w-16 mx-auto text-base-content/20 mb-4"
        fill="none"
        viewBox="0 0 24 24"
        stroke="currentColor"
      >
        <path
          stroke-linecap="round"
          stroke-linejoin="round"
          stroke-width="2"
          d="M12 8c-1.657 0-3 .895-3 2s1.343 2 3 2 3 .895 3 2-1.343 2-3 2m0-8c1.11 0 2.08.402 2.599 1M12 8V7m0 1v8m0 0v1m0-1c-1.11 0-2.08-.402-2.599-1M21 12a9 9 0 11-18 0 9 9 0 0118 0z"
        />
      </svg>
      <h3 class="text-lg font-medium text-base-content/60 mb-2">No commissions found</h3>
      <p class="text-base-content/40">
        Commissions will appear here as your agents sell policies.
      </p>
    </div>
    """
  end

  defp pagination(assigns) do
    total_pages = max(ceil(assigns.total_count / assigns.per_page), 1)
    assigns = assign(assigns, :total_pages, total_pages)

    ~H"""
    <div class="flex items-center justify-between mt-4">
      <div class="text-sm text-base-content/60">
        Showing <%= (@page - 1) * @per_page + 1 %> to <%= min(@page * @per_page, @total_count) %> of <%= @total_count %>
      </div>
      <div class="join">
        <button
          class="join-item btn btn-sm"
          phx-click="prev_page"
          disabled={@page == 1}
        >
          «
        </button>
        <button class="join-item btn btn-sm">
          Page <%= @page %> of <%= @total_pages %>
        </button>
        <button
          class="join-item btn btn-sm"
          phx-click="next_page"
          disabled={@page >= @total_pages}
        >
          »
        </button>
      </div>
    </div>
    """
  end

  defp status_badge(assigns) do
    colors =
      case assigns.status do
        :pending -> "badge-warning"
        :credited -> "badge-info"
        :settled -> "badge-success"
        :reversed -> "badge-error"
        _ -> "badge-ghost"
      end

    assigns = assign(assigns, :colors, colors)

    ~H"""
    <span class={"badge #{@colors} badge-sm"}>
      <%= format_status(@status) %>
    </span>
    """
  end

  defp recipient_badge(assigns) do
    {colors, label} =
      case assigns.type do
        :broker -> {"badge-primary", "Broker"}
        :agent -> {"badge-secondary", "Agent"}
        :platform -> {"badge-accent", "Platform"}
        _ -> {"badge-ghost", "Unknown"}
      end

    assigns = assign(assigns, colors: colors, label: label)

    ~H"""
    <span class={"badge #{@colors} badge-sm"}>
      <%= @label %>
    </span>
    """
  end

  defp loading_skeleton(assigns) do
    ~H"""
    <div class="space-y-6">
      <!-- Stats Skeleton -->
      <div class="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-4 gap-4">
        <%= for _ <- 1..4 do %>
          <div class="card bg-base-100 shadow">
            <div class="card-body">
              <div class="skeleton h-4 w-24 mb-2"></div>
              <div class="skeleton h-8 w-32 mb-1"></div>
              <div class="skeleton h-3 w-20"></div>
            </div>
          </div>
        <% end %>
      </div>

      <!-- Table Skeleton -->
      <div class="card bg-base-100 shadow">
        <div class="card-body">
          <div class="skeleton h-6 w-48 mb-4"></div>
          <div class="space-y-3">
            <%= for _ <- 1..5 do %>
              <div class="flex gap-4">
                <div class="skeleton h-4 w-24"></div>
                <div class="skeleton h-4 w-32"></div>
                <div class="skeleton h-4 w-16"></div>
                <div class="skeleton h-4 w-12"></div>
                <div class="skeleton h-4 w-20"></div>
                <div class="skeleton h-4 w-16"></div>
              </div>
            <% end %>
          </div>
        </div>
      </div>
    </div>
    """
  end

  # ============================================================================
  # Private Helpers
  # ============================================================================

  defp load_commission_data(broker_id, assigns) do
    case Brokers.get_broker(broker_id) do
      nil ->
        {:error, :broker_not_found}

      broker ->
        # Build query options from filters
        opts =
          []
          |> maybe_add_opt(:status, assigns.status_filter)
          |> maybe_add_opt(:start_date, assigns.start_date)
          |> maybe_add_opt(:end_date, assigns.end_date)
          |> Keyword.put(:limit, @per_page)
          |> Keyword.put(:offset, (assigns.page - 1) * @per_page)

        # Get totals for the broker
        totals = Commissions.get_commission_totals(:broker, broker_id)

        # Get paginated commissions
        commissions =
          Commissions.list_commissions_for_recipient(:broker, broker_id, opts)
          |> preload_commission_associations()

        # Get total count for pagination
        count_opts =
          []
          |> maybe_add_opt(:status, assigns.status_filter)

        total_count = Commissions.count_commissions_for_recipient(:broker, broker_id, count_opts)

        {:ok,
         %{
           broker: broker,
           totals: totals,
           commissions: commissions,
           total_count: total_count
         }}
    end
  end

  defp preload_commission_associations(commissions) do
    InsurLedger.Repo.preload(commissions, [:policy])
  end

  defp maybe_add_opt(opts, _key, nil), do: opts
  defp maybe_add_opt(opts, key, value), do: Keyword.put(opts, key, value)

  defp parse_status_filter(""), do: nil
  defp parse_status_filter(nil), do: nil

  defp parse_status_filter(status) when is_binary(status) do
    case status do
      "pending" -> :pending
      "credited" -> :credited
      "settled" -> :settled
      "reversed" -> :reversed
      _ -> nil
    end
  end

  defp parse_date(""), do: nil
  defp parse_date(nil), do: nil

  defp parse_date(date_string) when is_binary(date_string) do
    case Date.from_iso8601(date_string) do
      {:ok, date} -> date
      {:error, _} -> nil
    end
  end

  defp format_date_input(nil), do: ""

  defp format_date_input(%Date{} = date) do
    Date.to_iso8601(date)
  end

  defp format_status(status) do
    status
    |> Atom.to_string()
    |> String.capitalize()
  end

  defp format_currency(nil, _currency), do: "—"
  defp format_currency(0, _currency), do: "—"

  defp format_currency(amount, currency) when is_integer(amount) do
    # Amount is in smallest unit (pesewas/kobo)
    major = div(amount, 100)
    minor = rem(amount, 100)
    symbol = currency_symbol(currency)
    "#{symbol}#{:erlang.float_to_binary(major + minor / 100, decimals: 2)}"
  end

  defp format_currency(%Decimal{} = amount, currency) do
    symbol = currency_symbol(currency)
    formatted = Decimal.round(amount, 2) |> Decimal.to_string()
    "#{symbol}#{formatted}"
  end

  defp currency_symbol("GHS"), do: "GH₵"
  defp currency_symbol("NGN"), do: "₦"
  defp currency_symbol(_), do: "$"

  defp format_policy_type(nil), do: "—"

  defp format_policy_type(type) do
    type
    |> Atom.to_string()
    |> String.replace("_", " ")
    |> String.capitalize()
  end

  defp has_active_filters?(assigns) do
    assigns.status_filter != nil or assigns.start_date != nil or assigns.end_date != nil
  end
end
