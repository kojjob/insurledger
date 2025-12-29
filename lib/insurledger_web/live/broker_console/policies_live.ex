defmodule InsurLedgerWeb.BrokerConsole.PoliciesLive do
  @moduledoc """
  LiveView for the broker's policies overview.

  Displays all policies from the broker's agents with comprehensive filtering
  and search capabilities. Supports real-time updates via PubSub.
  """
  use InsurLedgerWeb, :live_view

  alias InsurLedger.BrokerConsole
  alias InsurLedger.Insurance.{Policies, Agents}
  alias InsurLedgerWeb.BrokerLayout

  @per_page 20

  # ============================================================================
  # Mount & Handle Params
  # ============================================================================

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> assign(:loading, true)
      |> assign(:status_filter, nil)
      |> assign(:policy_type_filter, nil)
      |> assign(:agent_filter, nil)
      |> assign(:search_query, "")
      |> assign(:show_filters, false)
      |> assign(:page, 1)
      |> assign(:agents, [])

    {:ok, socket}
  end

  @impl true
  def handle_params(%{"broker_id" => broker_id}, _uri, socket) do
    if connected?(socket) do
      BrokerConsole.subscribe(broker_id, :policies)
      send(self(), {:load_data, broker_id})
    end

    {:noreply, assign(socket, :broker_id, broker_id)}
  end

  # ============================================================================
  # Handle Info
  # ============================================================================

  @impl true
  def handle_info({:load_data, broker_id}, socket) do
    case BrokerConsole.get_broker(broker_id) do
      {:ok, broker} ->
        agents = Agents.list_agents_for_broker(broker_id, order_by: [asc: :first_name])
        stats = load_policy_stats(broker_id)
        policies = load_policies(socket)

        socket =
          socket
          |> assign(:loading, false)
          |> assign(:broker, broker)
          |> assign(:agents, agents)
          |> assign(:stats, stats)
          |> assign(:policies, policies)
          |> assign(:total_count, count_policies(socket))

        {:noreply, socket}

      {:error, _reason} ->
        {:noreply,
         socket
         |> put_flash(:error, "Broker not found")
         |> push_navigate(to: ~p"/broker/dashboard")}
    end
  end

  # Real-time policy updates
  def handle_info({:new_policy, _policy}, socket) do
    # Reload data when a new policy is created
    send(self(), {:load_data, socket.assigns.broker_id})
    {:noreply, socket}
  end

  def handle_info({:policy_status_changed, _policy}, socket) do
    # Reload data when policy status changes
    send(self(), {:load_data, socket.assigns.broker_id})
    {:noreply, socket}
  end

  # ============================================================================
  # Handle Events
  # ============================================================================

  @impl true
  def handle_event("toggle_filters", _params, socket) do
    {:noreply, assign(socket, :show_filters, !socket.assigns.show_filters)}
  end

  def handle_event("filter", params, socket) do
    status = parse_filter_value(params["status"])
    policy_type = parse_filter_value(params["policy_type"])
    agent_id = parse_filter_value(params["agent_id"])

    socket =
      socket
      |> assign(:status_filter, status)
      |> assign(:policy_type_filter, policy_type)
      |> assign(:agent_filter, agent_id)
      |> assign(:page, 1)
      |> assign(:loading, true)

    policies = load_policies(socket)
    total_count = count_policies(socket)

    {:noreply,
     socket
     |> assign(:policies, policies)
     |> assign(:total_count, total_count)
     |> assign(:loading, false)}
  end

  def handle_event("search", %{"query" => query}, socket) do
    socket =
      socket
      |> assign(:search_query, query)
      |> assign(:page, 1)
      |> assign(:loading, true)

    policies =
      if String.length(query) >= 2 do
        Policies.search_policies(socket.assigns.broker_id, query)
      else
        load_policies(socket)
      end

    total_count =
      if String.length(query) >= 2 do
        length(policies)
      else
        count_policies(socket)
      end

    {:noreply,
     socket
     |> assign(:policies, policies)
     |> assign(:total_count, total_count)
     |> assign(:loading, false)}
  end

  def handle_event("clear_search", _params, socket) do
    socket =
      socket
      |> assign(:search_query, "")
      |> assign(:page, 1)

    policies = load_policies(socket)
    total_count = count_policies(socket)

    {:noreply,
     socket
     |> assign(:policies, policies)
     |> assign(:total_count, total_count)}
  end

  def handle_event("clear_filters", _params, socket) do
    socket =
      socket
      |> assign(:status_filter, nil)
      |> assign(:policy_type_filter, nil)
      |> assign(:agent_filter, nil)
      |> assign(:search_query, "")
      |> assign(:page, 1)

    policies = load_policies(socket)
    total_count = count_policies(socket)

    {:noreply,
     socket
     |> assign(:policies, policies)
     |> assign(:total_count, total_count)}
  end

  def handle_event("remove_filter", %{"filter" => filter}, socket) do
    socket =
      case filter do
        "status" -> assign(socket, :status_filter, nil)
        "policy_type" -> assign(socket, :policy_type_filter, nil)
        "agent" -> assign(socket, :agent_filter, nil)
        _ -> socket
      end
      |> assign(:page, 1)

    policies = load_policies(socket)
    total_count = count_policies(socket)

    {:noreply,
     socket
     |> assign(:policies, policies)
     |> assign(:total_count, total_count)}
  end

  def handle_event("next_page", _params, socket) do
    new_page = socket.assigns.page + 1
    max_pages = ceil(socket.assigns.total_count / @per_page)

    if new_page <= max_pages do
      socket = assign(socket, :page, new_page)
      policies = load_policies(socket)
      {:noreply, assign(socket, :policies, policies)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("prev_page", _params, socket) do
    new_page = max(1, socket.assigns.page - 1)
    socket = assign(socket, :page, new_page)
    policies = load_policies(socket)
    {:noreply, assign(socket, :policies, policies)}
  end

  # ============================================================================
  # Private Functions
  # ============================================================================

  defp load_policy_stats(broker_id) do
    # Get totals for different statuses
    active_stats = Policies.get_premium_totals_for_broker(broker_id, status: :active)
    pending_stats = Policies.get_premium_totals_for_broker(broker_id, status: :pending_payment)
    draft_stats = Policies.get_premium_totals_for_broker(broker_id, status: :draft)
    submitted_stats = Policies.get_premium_totals_for_broker(broker_id, status: :submitted)

    %{
      active_count: active_stats[:count] || 0,
      active_premium: active_stats[:total_premium] || 0,
      pending_count: pending_stats[:count] || 0,
      pending_premium: pending_stats[:total_premium] || 0,
      draft_count: draft_stats[:count] || 0,
      submitted_count: submitted_stats[:count] || 0
    }
  end

  defp load_policies(socket) do
    broker_id = socket.assigns.broker_id
    offset = (socket.assigns.page - 1) * @per_page

    opts =
      [limit: @per_page, offset: offset]
      |> maybe_add_opt(:status, socket.assigns[:status_filter])
      |> maybe_add_opt(:policy_type, socket.assigns[:policy_type_filter])
      |> maybe_add_opt(:agent_id, socket.assigns[:agent_filter])

    Policies.list_policies_for_broker(broker_id, opts)
  end

  defp count_policies(socket) do
    broker_id = socket.assigns.broker_id

    opts =
      []
      |> maybe_add_opt(:status, socket.assigns[:status_filter])
      |> maybe_add_opt(:policy_type, socket.assigns[:policy_type_filter])
      |> maybe_add_opt(:agent_id, socket.assigns[:agent_filter])

    Policies.count_policies_for_broker(broker_id, opts)
  end

  defp maybe_add_opt(opts, _key, nil), do: opts
  defp maybe_add_opt(opts, key, value), do: Keyword.put(opts, key, value)

  defp parse_filter_value(""), do: nil
  defp parse_filter_value(nil), do: nil
  defp parse_filter_value(value), do: value

  defp has_active_filters?(assigns) do
    assigns.status_filter != nil or
      assigns.policy_type_filter != nil or
      assigns.agent_filter != nil
  end

  defp format_currency(amount, currency) when is_integer(amount) do
    symbol = if currency == "NGN", do: "₦", else: "GH₵"
    major = div(amount, 100)
    minor = rem(amount, 100)
    "#{symbol}#{:erlang.float_to_binary(major + minor / 100, decimals: 2)}"
  end

  defp format_currency(_, _), do: "—"

  defp format_date(nil), do: "—"

  defp format_date(date) do
    Calendar.strftime(date, "%b %d, %Y")
  end

  defp policy_type_label(type) when is_atom(type), do: policy_type_label(Atom.to_string(type))

  defp policy_type_label("motor"), do: "Motor"
  defp policy_type_label("health"), do: "Health"
  defp policy_type_label("life"), do: "Life"
  defp policy_type_label("property"), do: "Property"
  defp policy_type_label("travel"), do: "Travel"
  defp policy_type_label("marine"), do: "Marine"
  defp policy_type_label("liability"), do: "Liability"
  defp policy_type_label(other), do: String.capitalize(to_string(other))

  defp status_label(status) when is_atom(status), do: status_label(Atom.to_string(status))

  defp status_label("draft"), do: "Draft"
  defp status_label("pending_payment"), do: "Pending Payment"
  defp status_label("paid"), do: "Paid"
  defp status_label("submitted"), do: "Submitted"
  defp status_label("active"), do: "Active"
  defp status_label("expired"), do: "Expired"
  defp status_label("cancelled"), do: "Cancelled"
  defp status_label("rejected"), do: "Rejected"
  defp status_label(other), do: String.capitalize(to_string(other))

  defp agent_name(nil), do: "Unknown"
  defp agent_name(%{first_name: first, last_name: last}), do: "#{first} #{last}"

  defp find_agent(agents, agent_id) do
    Enum.find(agents, fn a -> a.id == agent_id end)
  end

  # ============================================================================
  # Render
  # ============================================================================

  @impl true
  def render(assigns) do
    ~H"""
    <BrokerLayout.console broker_id={@broker_id} active_page={:policies}>
      <:page_title>Policies</:page_title>
      <:subtitle>Overview of all policies from your agents</:subtitle>
      <:actions>
        <button
          phx-click="toggle_filters"
          class="btn btn-ghost btn-sm gap-2"
        >
          <svg xmlns="http://www.w3.org/2000/svg" class="h-4 w-4" fill="none" viewBox="0 0 24 24" stroke="currentColor">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M3 4a1 1 0 011-1h16a1 1 0 011 1v2.586a1 1 0 01-.293.707l-6.414 6.414a1 1 0 00-.293.707V17l-4 4v-6.586a1 1 0 00-.293-.707L3.293 7.293A1 1 0 013 6.586V4z" />
          </svg>
          Filters
          <%= if has_active_filters?(assigns) do %>
            <span class="badge badge-primary badge-xs"></span>
          <% end %>
        </button>
      </:actions>

      <:content>
        <%= if @loading do %>
          <.loading_skeleton />
        <% else %>
          <!-- Stats Grid -->
          <.stats_grid stats={@stats} />

          <!-- Search Bar -->
          <.search_bar search_query={@search_query} />

          <!-- Filter Panel -->
          <.filter_panel
            :if={@show_filters}
            status_filter={@status_filter}
            policy_type_filter={@policy_type_filter}
            agent_filter={@agent_filter}
            agents={@agents}
          />

          <!-- Active Filters -->
          <.active_filters_bar
            :if={has_active_filters?(assigns)}
            status_filter={@status_filter}
            policy_type_filter={@policy_type_filter}
            agent_filter={@agent_filter}
            agents={@agents}
          />

          <!-- Policies Table -->
          <.policies_table
            policies={@policies}
            agents={@agents}
            total_count={@total_count}
            page={@page}
            per_page={@per_page}
          />

          <!-- Pagination -->
          <.pagination
            :if={@total_count > @per_page}
            page={@page}
            total_count={@total_count}
            per_page={@per_page}
          />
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
    <div class="stats stats-vertical lg:stats-horizontal shadow-sm bg-base-100 w-full mb-6">
      <div class="stat">
        <div class="stat-figure text-success">
          <svg xmlns="http://www.w3.org/2000/svg" class="h-8 w-8" fill="none" viewBox="0 0 24 24" stroke="currentColor">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M9 12l2 2 4-4m6 2a9 9 0 11-18 0 9 9 0 0118 0z" />
          </svg>
        </div>
        <div class="stat-title">Active Policies</div>
        <div class="stat-value text-success"><%= @stats.active_count %></div>
        <div class="stat-desc">Total active coverage</div>
      </div>

      <div class="stat">
        <div class="stat-figure text-warning">
          <svg xmlns="http://www.w3.org/2000/svg" class="h-8 w-8" fill="none" viewBox="0 0 24 24" stroke="currentColor">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M12 8v4l3 3m6-3a9 9 0 11-18 0 9 9 0 0118 0z" />
          </svg>
        </div>
        <div class="stat-title">Pending Payment</div>
        <div class="stat-value text-warning"><%= @stats.pending_count %></div>
        <div class="stat-desc">Awaiting customer payment</div>
      </div>

      <div class="stat">
        <div class="stat-figure text-info">
          <svg xmlns="http://www.w3.org/2000/svg" class="h-8 w-8" fill="none" viewBox="0 0 24 24" stroke="currentColor">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M9 12h6m-6 4h6m2 5H7a2 2 0 01-2-2V5a2 2 0 012-2h5.586a1 1 0 01.707.293l5.414 5.414a1 1 0 01.293.707V19a2 2 0 01-2 2z" />
          </svg>
        </div>
        <div class="stat-title">Submitted</div>
        <div class="stat-value text-info"><%= @stats.submitted_count %></div>
        <div class="stat-desc">Sent to insurer</div>
      </div>

      <div class="stat">
        <div class="stat-figure text-base-content/50">
          <svg xmlns="http://www.w3.org/2000/svg" class="h-8 w-8" fill="none" viewBox="0 0 24 24" stroke="currentColor">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M11 5H6a2 2 0 00-2 2v11a2 2 0 002 2h11a2 2 0 002-2v-5m-1.414-9.414a2 2 0 112.828 2.828L11.828 15H9v-2.828l8.586-8.586z" />
          </svg>
        </div>
        <div class="stat-title">Drafts</div>
        <div class="stat-value"><%= @stats.draft_count %></div>
        <div class="stat-desc">Not yet submitted</div>
      </div>
    </div>
    """
  end

  defp search_bar(assigns) do
    ~H"""
    <div class="mb-4">
      <form phx-submit="search" phx-change="search" class="relative">
        <input
          type="text"
          name="query"
          value={@search_query}
          placeholder="Search by customer name, phone, or policy number..."
          class="input input-bordered w-full pr-10"
          phx-debounce="300"
        />
        <%= if @search_query != "" do %>
          <button
            type="button"
            phx-click="clear_search"
            class="absolute right-3 top-1/2 -translate-y-1/2 text-base-content/50 hover:text-base-content"
          >
            <svg xmlns="http://www.w3.org/2000/svg" class="h-5 w-5" fill="none" viewBox="0 0 24 24" stroke="currentColor">
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M6 18L18 6M6 6l12 12" />
            </svg>
          </button>
        <% else %>
          <div class="absolute right-3 top-1/2 -translate-y-1/2 text-base-content/30">
            <svg xmlns="http://www.w3.org/2000/svg" class="h-5 w-5" fill="none" viewBox="0 0 24 24" stroke="currentColor">
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M21 21l-6-6m2-5a7 7 0 11-14 0 7 7 0 0114 0z" />
            </svg>
          </div>
        <% end %>
      </form>
    </div>
    """
  end

  defp filter_panel(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow-sm mb-4">
      <div class="card-body py-4">
        <form phx-change="filter" class="grid grid-cols-1 md:grid-cols-3 gap-4">
          <!-- Status Filter -->
          <div class="form-control">
            <label class="label">
              <span class="label-text font-medium">Status</span>
            </label>
            <select name="status" class="select select-bordered select-sm">
              <option value="">All Statuses</option>
              <option value="draft" selected={@status_filter == "draft"}>Draft</option>
              <option value="pending_payment" selected={@status_filter == "pending_payment"}>Pending Payment</option>
              <option value="paid" selected={@status_filter == "paid"}>Paid</option>
              <option value="submitted" selected={@status_filter == "submitted"}>Submitted</option>
              <option value="active" selected={@status_filter == "active"}>Active</option>
              <option value="expired" selected={@status_filter == "expired"}>Expired</option>
              <option value="cancelled" selected={@status_filter == "cancelled"}>Cancelled</option>
              <option value="rejected" selected={@status_filter == "rejected"}>Rejected</option>
            </select>
          </div>

          <!-- Policy Type Filter -->
          <div class="form-control">
            <label class="label">
              <span class="label-text font-medium">Policy Type</span>
            </label>
            <select name="policy_type" class="select select-bordered select-sm">
              <option value="">All Types</option>
              <option value="motor" selected={@policy_type_filter == "motor"}>Motor</option>
              <option value="health" selected={@policy_type_filter == "health"}>Health</option>
              <option value="life" selected={@policy_type_filter == "life"}>Life</option>
              <option value="property" selected={@policy_type_filter == "property"}>Property</option>
              <option value="travel" selected={@policy_type_filter == "travel"}>Travel</option>
              <option value="marine" selected={@policy_type_filter == "marine"}>Marine</option>
              <option value="liability" selected={@policy_type_filter == "liability"}>Liability</option>
            </select>
          </div>

          <!-- Agent Filter -->
          <div class="form-control">
            <label class="label">
              <span class="label-text font-medium">Agent</span>
            </label>
            <select name="agent_id" class="select select-bordered select-sm">
              <option value="">All Agents</option>
              <%= for agent <- @agents do %>
                <option value={agent.id} selected={@agent_filter == agent.id}>
                  <%= agent.first_name %> <%= agent.last_name %>
                </option>
              <% end %>
            </select>
          </div>
        </form>

        <div class="flex justify-end mt-2">
          <button phx-click="clear_filters" class="btn btn-ghost btn-xs">
            Clear All Filters
          </button>
        </div>
      </div>
    </div>
    """
  end

  defp active_filters_bar(assigns) do
    ~H"""
    <div class="flex flex-wrap gap-2 mb-4">
      <span class="text-sm text-base-content/60">Active filters:</span>

      <%= if @status_filter do %>
        <button
          phx-click="remove_filter"
          phx-value-filter="status"
          class="badge badge-primary gap-1"
        >
          Status: <%= status_label(@status_filter) %>
          <svg xmlns="http://www.w3.org/2000/svg" class="h-3 w-3" fill="none" viewBox="0 0 24 24" stroke="currentColor">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M6 18L18 6M6 6l12 12" />
          </svg>
        </button>
      <% end %>

      <%= if @policy_type_filter do %>
        <button
          phx-click="remove_filter"
          phx-value-filter="policy_type"
          class="badge badge-secondary gap-1"
        >
          Type: <%= policy_type_label(@policy_type_filter) %>
          <svg xmlns="http://www.w3.org/2000/svg" class="h-3 w-3" fill="none" viewBox="0 0 24 24" stroke="currentColor">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M6 18L18 6M6 6l12 12" />
          </svg>
        </button>
      <% end %>

      <%= if @agent_filter do %>
        <button
          phx-click="remove_filter"
          phx-value-filter="agent"
          class="badge badge-accent gap-1"
        >
          Agent: <%= agent_name(find_agent(@agents, @agent_filter)) %>
          <svg xmlns="http://www.w3.org/2000/svg" class="h-3 w-3" fill="none" viewBox="0 0 24 24" stroke="currentColor">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M6 18L18 6M6 6l12 12" />
          </svg>
        </button>
      <% end %>
    </div>
    """
  end

  defp policies_table(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow-sm">
      <div class="card-body p-0">
        <div class="overflow-x-auto">
          <table class="table table-zebra">
            <thead>
              <tr>
                <th>Policy</th>
                <th>Customer</th>
                <th>Agent</th>
                <th>Type</th>
                <th>Premium</th>
                <th>Status</th>
                <th>Created</th>
              </tr>
            </thead>
            <tbody>
              <%= if Enum.empty?(@policies) do %>
                <tr>
                  <td colspan="7" class="text-center py-8">
                    <.empty_state />
                  </td>
                </tr>
              <% else %>
                <%= for policy <- @policies do %>
                  <tr class="hover">
                    <td>
                      <div class="flex flex-col">
                        <span class="font-medium">
                          <%= policy.policy_number || policy.internal_reference %>
                        </span>
                        <span class="text-xs text-base-content/60">
                          <%= if policy.insurer, do: policy.insurer.name, else: "—" %>
                        </span>
                      </div>
                    </td>
                    <td>
                      <div class="flex flex-col">
                        <span><%= policy.customer_name || "—" %></span>
                        <span class="text-xs text-base-content/60">
                          <%= policy.customer_phone || "—" %>
                        </span>
                      </div>
                    </td>
                    <td>
                      <span class="text-sm">
                        <%= agent_name(find_agent(@agents, policy.agent_id)) %>
                      </span>
                    </td>
                    <td>
                      <.policy_type_badge type={policy.policy_type} />
                    </td>
                    <td>
                      <span class="font-medium">
                        <%= format_currency(policy.premium_amount, policy.currency) %>
                      </span>
                    </td>
                    <td>
                      <.status_badge status={policy.status} />
                    </td>
                    <td>
                      <span class="text-sm text-base-content/60">
                        <%= format_date(policy.inserted_at) %>
                      </span>
                    </td>
                  </tr>
                <% end %>
              <% end %>
            </tbody>
          </table>
        </div>

        <!-- Results count -->
        <div class="p-4 border-t border-base-200 text-sm text-base-content/60">
          Showing <%= min(@page * @per_page, @total_count) %> of <%= @total_count %> policies
        </div>
      </div>
    </div>
    """
  end

  defp status_badge(assigns) do
    status_class =
      case to_string(assigns.status) do
        "active" -> "badge-success"
        "paid" -> "badge-info"
        "submitted" -> "badge-info"
        "pending_payment" -> "badge-warning"
        "draft" -> "badge-ghost"
        "expired" -> "badge-neutral"
        "cancelled" -> "badge-error"
        "rejected" -> "badge-error"
        _ -> "badge-ghost"
      end

    assigns = assign(assigns, :status_class, status_class)

    ~H"""
    <span class={"badge badge-sm #{@status_class}"}>
      <%= status_label(@status) %>
    </span>
    """
  end

  defp policy_type_badge(assigns) do
    type_class =
      case to_string(assigns.type) do
        "motor" -> "badge-primary"
        "health" -> "badge-success"
        "life" -> "badge-secondary"
        "property" -> "badge-accent"
        "travel" -> "badge-info"
        "marine" -> "badge-warning"
        "liability" -> "badge-neutral"
        _ -> "badge-ghost"
      end

    assigns = assign(assigns, :type_class, type_class)

    ~H"""
    <span class={"badge badge-sm badge-outline #{@type_class}"}>
      <%= policy_type_label(@type) %>
    </span>
    """
  end

  defp pagination(assigns) do
    max_pages = ceil(assigns.total_count / assigns.per_page)
    assigns = assign(assigns, :max_pages, max_pages)

    ~H"""
    <div class="flex justify-center gap-2 mt-6">
      <button
        phx-click="prev_page"
        class="btn btn-sm btn-ghost"
        disabled={@page == 1}
      >
        <svg xmlns="http://www.w3.org/2000/svg" class="h-4 w-4" fill="none" viewBox="0 0 24 24" stroke="currentColor">
          <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M15 19l-7-7 7-7" />
        </svg>
        Previous
      </button>

      <span class="btn btn-sm btn-ghost no-animation">
        Page <%= @page %> of <%= @max_pages %>
      </span>

      <button
        phx-click="next_page"
        class="btn btn-sm btn-ghost"
        disabled={@page >= @max_pages}
      >
        Next
        <svg xmlns="http://www.w3.org/2000/svg" class="h-4 w-4" fill="none" viewBox="0 0 24 24" stroke="currentColor">
          <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M9 5l7 7-7 7" />
        </svg>
      </button>
    </div>
    """
  end

  defp loading_skeleton(assigns) do
    ~H"""
    <div class="animate-pulse">
      <!-- Stats skeleton -->
      <div class="stats stats-vertical lg:stats-horizontal shadow-sm bg-base-100 w-full mb-6">
        <%= for _ <- 1..4 do %>
          <div class="stat">
            <div class="stat-title bg-base-300 h-4 w-24 rounded"></div>
            <div class="stat-value bg-base-300 h-8 w-16 rounded mt-2"></div>
            <div class="stat-desc bg-base-300 h-3 w-32 rounded mt-1"></div>
          </div>
        <% end %>
      </div>

      <!-- Search skeleton -->
      <div class="bg-base-300 h-12 w-full rounded-lg mb-4"></div>

      <!-- Table skeleton -->
      <div class="card bg-base-100 shadow-sm">
        <div class="card-body p-0">
          <div class="overflow-x-auto">
            <table class="table">
              <thead>
                <tr>
                  <%= for _ <- 1..7 do %>
                    <th><div class="bg-base-300 h-4 w-20 rounded"></div></th>
                  <% end %>
                </tr>
              </thead>
              <tbody>
                <%= for _ <- 1..5 do %>
                  <tr>
                    <%= for _ <- 1..7 do %>
                      <td><div class="bg-base-300 h-4 w-24 rounded"></div></td>
                    <% end %>
                  </tr>
                <% end %>
              </tbody>
            </table>
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp empty_state(assigns) do
    ~H"""
    <div class="flex flex-col items-center py-8">
      <svg xmlns="http://www.w3.org/2000/svg" class="h-16 w-16 text-base-content/20 mb-4" fill="none" viewBox="0 0 24 24" stroke="currentColor">
        <path stroke-linecap="round" stroke-linejoin="round" stroke-width="1" d="M9 12h6m-6 4h6m2 5H7a2 2 0 01-2-2V5a2 2 0 012-2h5.586a1 1 0 01.707.293l5.414 5.414a1 1 0 01.293.707V19a2 2 0 01-2 2z" />
      </svg>
      <h3 class="text-lg font-medium text-base-content/60 mb-1">No policies found</h3>
      <p class="text-sm text-base-content/40">
        Try adjusting your filters or search query
      </p>
    </div>
    """
  end
end
