defmodule InsurLedgerWeb.BrokerConsole.DashboardLive do
  @moduledoc """
  LiveView for the Broker Console Dashboard.

  Provides an overview of the broker's brokerage including:
  - Agent statistics (total, active)
  - Policy statistics (total, by status)
  - Commission statistics (pending, credited)
  - Recent activity feeds
  - Real-time updates via PubSub

  Two views are supported:
  - Selector view (/dashboard): Shows broker selection when no broker_id
  - Detail view (/dashboard/:broker_id): Full dashboard for selected broker
  """

  use InsurLedgerWeb, :live_view

  alias InsurLedger.BrokerConsole
  alias InsurLedger.Insurance.Brokers
  alias InsurLedgerWeb.BrokerLayout

  require Logger

  # ============================================================================
  # LiveView Callbacks
  # ============================================================================

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> assign(:page_title, "Broker Dashboard")
      |> assign(:active_page, :dashboard)
      |> assign(:loading, true)
      |> assign(:broker, nil)
      |> assign(:broker_id, nil)
      |> assign(:stats, nil)
      |> assign(:balance, Decimal.new(0))
      |> assign(:recent_agents, [])
      |> assign(:recent_policies, [])
      |> assign(:recent_commissions, [])
      |> assign(:brokers, [])

    {:ok, socket}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply, apply_action(socket, socket.assigns.live_action, params)}
  end

  defp apply_action(socket, :index, _params) do
    # Broker selector view - load all brokers
    if connected?(socket) do
      send(self(), :load_brokers)
    end

    socket
    |> assign(:page_title, "Select Broker")
    |> assign(:broker_id, nil)
    |> assign(:broker, nil)
    |> assign(:loading, true)
  end

  defp apply_action(socket, :show, %{"broker_id" => broker_id}) do
    # Detail view - load specific broker's dashboard
    if connected?(socket) do
      # Subscribe to broker's real-time events
      BrokerConsole.subscribe(broker_id)
      send(self(), {:load_dashboard, broker_id})
    end

    socket
    |> assign(:page_title, "Broker Dashboard")
    |> assign(:broker_id, broker_id)
    |> assign(:loading, true)
  end

  # ============================================================================
  # Event Handlers - Data Loading
  # ============================================================================

  @impl true
  def handle_info(:load_brokers, socket) do
    brokers = Brokers.list_brokers(limit: 50)

    socket =
      socket
      |> assign(:brokers, brokers)
      |> assign(:loading, false)

    {:noreply, socket}
  end

  @impl true
  def handle_info({:load_dashboard, broker_id}, socket) do
    case BrokerConsole.get_dashboard_data(broker_id) do
      {:ok, data} ->
        socket =
          socket
          |> assign(:broker, data.broker)
          |> assign(:stats, data.stats)
          |> assign(:balance, data.balance)
          |> assign(:recent_agents, data.recent_agents)
          |> assign(:recent_policies, data.recent_policies)
          |> assign(:recent_commissions, data.recent_commissions)
          |> assign(:loading, false)

        {:noreply, socket}

      {:error, :broker_not_found} ->
        socket =
          socket
          |> put_flash(:error, "Broker not found")
          |> push_navigate(to: ~p"/broker/dashboard")

        {:noreply, socket}
    end
  end

  # ============================================================================
  # Event Handlers - Real-time Updates
  # ============================================================================

  @impl true
  def handle_info({:new_policy, _policy}, socket) do
    # Reload dashboard data when a new policy is created
    send(self(), {:load_dashboard, socket.assigns.broker_id})
    {:noreply, socket}
  end

  @impl true
  def handle_info({:policy_status_changed, _policy}, socket) do
    send(self(), {:load_dashboard, socket.assigns.broker_id})
    {:noreply, socket}
  end

  @impl true
  def handle_info({:new_payment, _payment}, socket) do
    send(self(), {:load_dashboard, socket.assigns.broker_id})
    {:noreply, socket}
  end

  @impl true
  def handle_info({:new_commission, _commission}, socket) do
    send(self(), {:load_dashboard, socket.assigns.broker_id})
    {:noreply, socket}
  end

  @impl true
  def handle_info({:agent_updated, _agent}, socket) do
    send(self(), {:load_dashboard, socket.assigns.broker_id})
    {:noreply, socket}
  end

  @impl true
  def handle_info({:new_agent, _agent}, socket) do
    send(self(), {:load_dashboard, socket.assigns.broker_id})
    {:noreply, socket}
  end

  # ============================================================================
  # Render
  # ============================================================================

  @impl true
  def render(assigns) do
    ~H"""
    <%= if @broker_id do %>
      <.dashboard_view {assigns} />
    <% else %>
      <.broker_selector_view {assigns} />
    <% end %>
    """
  end

  # ============================================================================
  # View Components
  # ============================================================================

  defp broker_selector_view(assigns) do
    ~H"""
    <BrokerLayout.console broker={nil} broker_id={nil} active_page={:dashboard}>
      <:page_title>Select Broker</:page_title>
      <:subtitle>Choose a brokerage to view its dashboard</:subtitle>

      <:content>
        <div class="max-w-4xl mx-auto">
          <%= if @loading do %>
            <.loading_skeleton />
          <% else %>
            <%= if Enum.empty?(@brokers) do %>
              <.empty_state />
            <% else %>
              <.broker_grid brokers={@brokers} />
            <% end %>
          <% end %>
        </div>
      </:content>
    </BrokerLayout.console>
    """
  end

  defp dashboard_view(assigns) do
    ~H"""
    <BrokerLayout.console broker={@broker} broker_id={@broker_id} active_page={:dashboard}>
      <:page_title>Dashboard</:page_title>
      <:subtitle>
        <%= if @broker do %>
          Overview of {@broker.business_name}
        <% else %>
          Loading...
        <% end %>
      </:subtitle>

      <:actions>
        <a
          href={~p"/broker/agents/#{@broker_id}"}
          class="btn btn-secondary btn-sm gap-2"
        >
          <svg class="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M12 6v6m0 0v6m0-6h6m-6 0H6" />
          </svg>
          Invite Agent
        </a>
      </:actions>

      <:content>
        <%= if @loading do %>
          <.dashboard_loading_skeleton />
        <% else %>
          <div class="space-y-6 lg:space-y-8">
            <%!-- Stats Cards --%>
            <.stats_section stats={@stats} balance={@balance} broker={@broker} />

            <%!-- Activity Grid --%>
            <div class="grid grid-cols-1 lg:grid-cols-3 gap-6">
              <%!-- Recent Agents --%>
              <.recent_agents_card
                agents={@recent_agents}
                broker_id={@broker_id}
              />

              <%!-- Recent Policies --%>
              <.recent_policies_card
                policies={@recent_policies}
                broker_id={@broker_id}
              />

              <%!-- Recent Commissions --%>
              <.recent_commissions_card
                commissions={@recent_commissions}
                broker_id={@broker_id}
              />
            </div>
          </div>
        <% end %>
      </:content>
    </BrokerLayout.console>
    """
  end

  # ============================================================================
  # Stats Section
  # ============================================================================

  defp stats_section(assigns) do
    ~H"""
    <div class="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-4 lg:gap-6">
      <%!-- Total Agents --%>
      <.stat_card
        title="Total Agents"
        value={@stats.agents_count}
        subtitle={"#{@stats.active_agents_count} active"}
        icon="agents"
        color="secondary"
      />

      <%!-- Active Agents --%>
      <.stat_card
        title="Active Agents"
        value={@stats.active_agents_count}
        subtitle="Currently active"
        icon="check"
        color="success"
      />

      <%!-- Total Policies --%>
      <.stat_card
        title="Policies"
        value={@stats.policies_count}
        subtitle="All time"
        icon="policies"
        color="info"
      />

      <%!-- Commission Balance --%>
      <.stat_card
        title="Commission Balance"
        value={format_currency(@balance, @broker.preferred_currency)}
        subtitle="Available"
        icon="commissions"
        color="warning"
        is_currency={true}
      />
    </div>
    """
  end

  attr :title, :string, required: true
  attr :value, :any, required: true
  attr :subtitle, :string, default: nil
  attr :icon, :string, required: true
  attr :color, :string, default: "secondary"
  attr :is_currency, :boolean, default: false

  defp stat_card(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow-lg border border-base-content/5 hover:shadow-xl transition-shadow duration-300">
      <div class="card-body p-5">
        <div class="flex items-start justify-between">
          <div class="flex-1">
            <p class="text-sm font-medium text-base-content/60">{@title}</p>
            <p class={"text-2xl lg:text-3xl font-bold mt-1 #{if @is_currency, do: "text-#{@color}", else: "text-base-content"}"}>
              {@value}
            </p>
            <p :if={@subtitle} class="text-xs text-base-content/50 mt-1">{@subtitle}</p>
          </div>
          <div class={"w-12 h-12 rounded-xl bg-#{@color}/10 flex items-center justify-center"}>
            <.stat_icon name={@icon} class={"w-6 h-6 text-#{@color}"} />
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp stat_icon(%{name: "agents"} = assigns) do
    ~H"""
    <svg class={@class} fill="none" stroke="currentColor" viewBox="0 0 24 24">
      <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M17 20h5v-2a3 3 0 00-5.356-1.857M17 20H7m10 0v-2c0-.656-.126-1.283-.356-1.857M7 20H2v-2a3 3 0 015.356-1.857M7 20v-2c0-.656.126-1.283.356-1.857m0 0a5.002 5.002 0 019.288 0M15 7a3 3 0 11-6 0 3 3 0 016 0zm6 3a2 2 0 11-4 0 2 2 0 014 0zM7 10a2 2 0 11-4 0 2 2 0 014 0z" />
    </svg>
    """
  end

  defp stat_icon(%{name: "check"} = assigns) do
    ~H"""
    <svg class={@class} fill="none" stroke="currentColor" viewBox="0 0 24 24">
      <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M9 12l2 2 4-4m6 2a9 9 0 11-18 0 9 9 0 0118 0z" />
    </svg>
    """
  end

  defp stat_icon(%{name: "policies"} = assigns) do
    ~H"""
    <svg class={@class} fill="none" stroke="currentColor" viewBox="0 0 24 24">
      <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M9 12h6m-6 4h6m2 5H7a2 2 0 01-2-2V5a2 2 0 012-2h5.586a1 1 0 01.707.293l5.414 5.414a1 1 0 01.293.707V19a2 2 0 01-2 2z" />
    </svg>
    """
  end

  defp stat_icon(%{name: "commissions"} = assigns) do
    ~H"""
    <svg class={@class} fill="none" stroke="currentColor" viewBox="0 0 24 24">
      <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M12 8c-1.657 0-3 .895-3 2s1.343 2 3 2 3 .895 3 2-1.343 2-3 2m0-8c1.11 0 2.08.402 2.599 1M12 8V7m0 1v8m0 0v1m0-1c-1.11 0-2.08-.402-2.599-1M21 12a9 9 0 11-18 0 9 9 0 0118 0z" />
    </svg>
    """
  end

  # ============================================================================
  # Recent Agents Card
  # ============================================================================

  defp recent_agents_card(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow-lg border border-base-content/5">
      <div class="card-body p-5">
        <div class="flex items-center justify-between mb-4">
          <h3 class="font-semibold text-base-content">Recent Agents</h3>
          <a href={~p"/broker/agents/#{@broker_id}"} class="text-sm text-secondary hover:underline">
            View all
          </a>
        </div>

        <%= if Enum.empty?(@agents) do %>
          <.empty_list_state message="No agents yet" />
        <% else %>
          <div class="space-y-3">
            <%= for agent <- @agents do %>
              <.agent_list_item agent={agent} broker_id={@broker_id} />
            <% end %>
          </div>
        <% end %>
      </div>
    </div>
    """
  end

  defp agent_list_item(assigns) do
    ~H"""
    <a
      href={~p"/broker/agents/#{@broker_id}/#{@agent.id}"}
      class="flex items-center gap-3 p-2 rounded-lg hover:bg-base-200 transition-colors"
    >
      <div class="w-10 h-10 rounded-full bg-gradient-to-br from-secondary/20 to-secondary/30 flex items-center justify-center text-secondary font-semibold text-sm">
        {get_initials(@agent)}
      </div>
      <div class="flex-1 min-w-0">
        <p class="font-medium text-base-content truncate text-sm">
          {@agent.first_name} {@agent.last_name}
        </p>
        <p class="text-xs text-base-content/50 truncate">{@agent.phone}</p>
      </div>
      <.status_badge status={@agent.status} />
    </a>
    """
  end

  # ============================================================================
  # Recent Policies Card
  # ============================================================================

  defp recent_policies_card(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow-lg border border-base-content/5">
      <div class="card-body p-5">
        <div class="flex items-center justify-between mb-4">
          <h3 class="font-semibold text-base-content">Recent Policies</h3>
          <a href={~p"/broker/policies/#{@broker_id}"} class="text-sm text-secondary hover:underline">
            View all
          </a>
        </div>

        <%= if Enum.empty?(@policies) do %>
          <.empty_list_state message="No policies yet" />
        <% else %>
          <div class="space-y-3">
            <%= for policy <- @policies do %>
              <.policy_list_item policy={policy} />
            <% end %>
          </div>
        <% end %>
      </div>
    </div>
    """
  end

  defp policy_list_item(assigns) do
    ~H"""
    <div class="flex items-center gap-3 p-2 rounded-lg hover:bg-base-200 transition-colors">
      <div class="w-10 h-10 rounded-xl bg-info/10 flex items-center justify-center">
        <svg class="w-5 h-5 text-info" fill="none" stroke="currentColor" viewBox="0 0 24 24">
          <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M9 12h6m-6 4h6m2 5H7a2 2 0 01-2-2V5a2 2 0 012-2h5.586a1 1 0 01.707.293l5.414 5.414a1 1 0 01.293.707V19a2 2 0 01-2 2z" />
        </svg>
      </div>
      <div class="flex-1 min-w-0">
        <p class="font-medium text-base-content truncate text-sm">
          {@policy.policy_number || "Draft Policy"}
        </p>
        <p class="text-xs text-base-content/50 truncate">
          {@policy.customer_name} - {format_policy_type(@policy.policy_type)}
        </p>
      </div>
      <.status_badge status={@policy.status} />
    </div>
    """
  end

  # ============================================================================
  # Recent Commissions Card
  # ============================================================================

  defp recent_commissions_card(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow-lg border border-base-content/5">
      <div class="card-body p-5">
        <div class="flex items-center justify-between mb-4">
          <h3 class="font-semibold text-base-content">Recent Commissions</h3>
          <a href={~p"/broker/commissions/#{@broker_id}"} class="text-sm text-secondary hover:underline">
            View all
          </a>
        </div>

        <%= if Enum.empty?(@commissions) do %>
          <.empty_list_state message="No commissions yet" />
        <% else %>
          <div class="space-y-3">
            <%= for commission <- @commissions do %>
              <.commission_list_item commission={commission} />
            <% end %>
          </div>
        <% end %>
      </div>
    </div>
    """
  end

  defp commission_list_item(assigns) do
    ~H"""
    <div class="flex items-center gap-3 p-2 rounded-lg hover:bg-base-200 transition-colors">
      <div class={"w-10 h-10 rounded-xl flex items-center justify-center #{commission_bg_class(@commission.status)}"}>
        <svg class={"w-5 h-5 #{commission_icon_class(@commission.status)}"} fill="none" stroke="currentColor" viewBox="0 0 24 24">
          <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M12 8c-1.657 0-3 .895-3 2s1.343 2 3 2 3 .895 3 2-1.343 2-3 2m0-8c1.11 0 2.08.402 2.599 1M12 8V7m0 1v8m0 0v1m0-1c-1.11 0-2.08-.402-2.599-1M21 12a9 9 0 11-18 0 9 9 0 0118 0z" />
        </svg>
      </div>
      <div class="flex-1 min-w-0">
        <p class="font-medium text-base-content truncate text-sm">
          {format_currency(@commission.amount, @commission.currency)}
        </p>
        <p class="text-xs text-base-content/50 truncate">
          {format_recipient_type(@commission.recipient_type)} - {@commission.rate}%
        </p>
      </div>
      <.status_badge status={@commission.status} />
    </div>
    """
  end

  # ============================================================================
  # Broker Grid (Selector View)
  # ============================================================================

  defp broker_grid(assigns) do
    ~H"""
    <div class="grid grid-cols-1 md:grid-cols-2 gap-4">
      <%= for broker <- @brokers do %>
        <a
          href={~p"/broker/dashboard/#{broker.id}"}
          class="card bg-base-100 shadow-lg border border-base-content/5 hover:shadow-xl hover:border-secondary/20 transition-all duration-300 group"
        >
          <div class="card-body p-5">
            <div class="flex items-start gap-4">
              <div class="w-14 h-14 rounded-xl bg-gradient-to-br from-secondary to-secondary/80 flex items-center justify-center text-secondary-content font-bold text-lg shadow-lg shadow-secondary/20">
                {String.slice(broker.business_name, 0, 2) |> String.upcase()}
              </div>
              <div class="flex-1 min-w-0">
                <h3 class="font-semibold text-base-content group-hover:text-secondary transition-colors truncate">
                  {broker.business_name}
                </h3>
                <p class="text-sm text-base-content/60 truncate">{broker.contact_email}</p>
                <div class="flex items-center gap-2 mt-2">
                  <.status_badge status={broker.status} />
                  <span class="text-xs text-base-content/40">{broker.preferred_currency}</span>
                </div>
              </div>
              <svg class="w-5 h-5 text-base-content/30 group-hover:text-secondary group-hover:translate-x-1 transition-all" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M9 5l7 7-7 7" />
              </svg>
            </div>
          </div>
        </a>
      <% end %>
    </div>
    """
  end

  # ============================================================================
  # Loading & Empty States
  # ============================================================================

  defp loading_skeleton(assigns) do
    ~H"""
    <div class="grid grid-cols-1 md:grid-cols-2 gap-4">
      <%= for _ <- 1..4 do %>
        <div class="card bg-base-100 shadow-lg border border-base-content/5 animate-pulse">
          <div class="card-body p-5">
            <div class="flex items-start gap-4">
              <div class="w-14 h-14 rounded-xl bg-base-300"></div>
              <div class="flex-1 space-y-2">
                <div class="h-5 bg-base-300 rounded w-3/4"></div>
                <div class="h-4 bg-base-300 rounded w-1/2"></div>
                <div class="h-3 bg-base-300 rounded w-1/4"></div>
              </div>
            </div>
          </div>
        </div>
      <% end %>
    </div>
    """
  end

  defp dashboard_loading_skeleton(assigns) do
    ~H"""
    <div class="space-y-6 lg:space-y-8 animate-pulse">
      <%!-- Stats skeleton --%>
      <div class="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-4 lg:gap-6">
        <%= for _ <- 1..4 do %>
          <div class="card bg-base-100 shadow-lg border border-base-content/5">
            <div class="card-body p-5">
              <div class="space-y-3">
                <div class="h-4 bg-base-300 rounded w-1/2"></div>
                <div class="h-8 bg-base-300 rounded w-3/4"></div>
                <div class="h-3 bg-base-300 rounded w-1/3"></div>
              </div>
            </div>
          </div>
        <% end %>
      </div>

      <%!-- Activity grid skeleton --%>
      <div class="grid grid-cols-1 lg:grid-cols-3 gap-6">
        <%= for _ <- 1..3 do %>
          <div class="card bg-base-100 shadow-lg border border-base-content/5">
            <div class="card-body p-5">
              <div class="h-6 bg-base-300 rounded w-1/3 mb-4"></div>
              <div class="space-y-3">
                <%= for _ <- 1..3 do %>
                  <div class="flex items-center gap-3">
                    <div class="w-10 h-10 rounded-full bg-base-300"></div>
                    <div class="flex-1 space-y-2">
                      <div class="h-4 bg-base-300 rounded w-3/4"></div>
                      <div class="h-3 bg-base-300 rounded w-1/2"></div>
                    </div>
                  </div>
                <% end %>
              </div>
            </div>
          </div>
        <% end %>
      </div>
    </div>
    """
  end

  defp empty_state(assigns) do
    ~H"""
    <div class="text-center py-12">
      <div class="w-20 h-20 rounded-full bg-base-200 flex items-center justify-center mx-auto mb-4">
        <svg class="w-10 h-10 text-base-content/30" fill="none" stroke="currentColor" viewBox="0 0 24 24">
          <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M19 21V5a2 2 0 00-2-2H7a2 2 0 00-2 2v16m14 0h2m-2 0h-5m-9 0H3m2 0h5M9 7h1m-1 4h1m4-4h1m-1 4h1m-5 10v-5a1 1 0 011-1h2a1 1 0 011 1v5m-4 0h4" />
        </svg>
      </div>
      <h3 class="text-lg font-semibold text-base-content mb-2">No brokerages found</h3>
      <p class="text-base-content/60 mb-6">Get started by creating your first brokerage.</p>
      <button class="btn btn-secondary">
        <svg class="w-5 h-5 mr-2" fill="none" stroke="currentColor" viewBox="0 0 24 24">
          <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M12 6v6m0 0v6m0-6h6m-6 0H6" />
        </svg>
        Create Brokerage
      </button>
    </div>
    """
  end

  defp empty_list_state(assigns) do
    ~H"""
    <div class="text-center py-6">
      <div class="w-12 h-12 rounded-full bg-base-200 flex items-center justify-center mx-auto mb-3">
        <svg class="w-6 h-6 text-base-content/30" fill="none" stroke="currentColor" viewBox="0 0 24 24">
          <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M20 13V6a2 2 0 00-2-2H6a2 2 0 00-2 2v7m16 0v5a2 2 0 01-2 2H6a2 2 0 01-2-2v-5m16 0h-2.586a1 1 0 00-.707.293l-2.414 2.414a1 1 0 01-.707.293h-3.172a1 1 0 01-.707-.293l-2.414-2.414A1 1 0 006.586 13H4" />
        </svg>
      </div>
      <p class="text-sm text-base-content/50">{@message}</p>
    </div>
    """
  end

  # ============================================================================
  # Status Badge
  # ============================================================================

  defp status_badge(assigns) do
    ~H"""
    <span class={"badge badge-sm #{status_badge_class(@status)}"}>
      {format_status(@status)}
    </span>
    """
  end

  defp status_badge_class(status) do
    case status do
      :active -> "badge-success"
      :pending -> "badge-warning"
      :pending_verification -> "badge-warning"
      :pending_kyc -> "badge-warning"
      :suspended -> "badge-error"
      :credited -> "badge-success"
      :paid -> "badge-success"
      :success -> "badge-success"
      :failed -> "badge-error"
      :draft -> "badge-ghost"
      _ -> "badge-ghost"
    end
  end

  # ============================================================================
  # Helpers
  # ============================================================================

  defp get_initials(agent) do
    first = String.slice(agent.first_name || "", 0, 1)
    last = String.slice(agent.last_name || "", 0, 1)
    String.upcase("#{first}#{last}")
  end

  defp format_currency(amount, currency) when is_struct(amount, Decimal) do
    # Amount is in smallest unit (pesewas/kobo), convert to main unit
    main_amount = Decimal.div(amount, Decimal.new(100))
    symbol = currency_symbol(currency)
    "#{symbol}#{Decimal.round(main_amount, 2)}"
  end

  defp format_currency(amount, currency) when is_integer(amount) do
    format_currency(Decimal.new(amount), currency)
  end

  defp format_currency(_amount, currency) do
    "#{currency_symbol(currency)}0.00"
  end

  defp currency_symbol("GHS"), do: "GH₵"
  defp currency_symbol("NGN"), do: "₦"
  defp currency_symbol(_), do: "$"

  defp format_status(status) do
    status
    |> to_string()
    |> String.replace("_", " ")
    |> String.capitalize()
  end

  defp format_policy_type(type) when is_atom(type) do
    type
    |> to_string()
    |> String.capitalize()
  end

  defp format_policy_type(type) when is_binary(type) do
    String.capitalize(type)
  end

  defp format_policy_type(_), do: "Policy"

  defp format_recipient_type(:agent), do: "Agent"
  defp format_recipient_type(:broker), do: "Broker"
  defp format_recipient_type(:platform), do: "Platform"
  defp format_recipient_type(_), do: "Other"

  defp commission_bg_class(:credited), do: "bg-success/10"
  defp commission_bg_class(:pending), do: "bg-warning/10"
  defp commission_bg_class(_), do: "bg-base-200"

  defp commission_icon_class(:credited), do: "text-success"
  defp commission_icon_class(:pending), do: "text-warning"
  defp commission_icon_class(_), do: "text-base-content/50"
end
