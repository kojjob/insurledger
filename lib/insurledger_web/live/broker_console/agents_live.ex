defmodule InsurLedgerWeb.BrokerConsole.AgentsLive do
  @moduledoc """
  LiveView for the Broker Console Agents page.

  Provides comprehensive agent management including:
  - Agent listing with filtering and search
  - Pending invitations display
  - Agent invitation modal
  - Quick actions (activate, suspend, view)
  - Real-time updates via PubSub

  Route: /broker/agents/:broker_id
  """

  use InsurLedgerWeb, :live_view

  alias InsurLedger.BrokerConsole
  alias InsurLedger.Insurance.{Agents, AgentInvitations, Brokers}
  alias InsurLedgerWeb.BrokerLayout

  require Logger

  # ============================================================================
  # LiveView Callbacks
  # ============================================================================

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> assign(:page_title, "Agents")
      |> assign(:active_page, :agents)
      |> assign(:loading, true)
      |> assign(:broker, nil)
      |> assign(:broker_id, nil)
      |> assign(:agents, [])
      |> assign(:invitations, [])
      |> assign(:total_agents, 0)
      |> assign(:agent_stats, %{})
      |> assign(:invitation_stats, %{})
      # Filters
      |> assign(:search_query, "")
      |> assign(:status_filter, nil)
      |> assign(:view_mode, :agents)
      # Modal
      |> assign(:show_invite_modal, false)
      |> assign(:invite_form, to_form(invite_changeset()))

    {:ok, socket}
  end

  @impl true
  def handle_params(%{"broker_id" => broker_id}, _uri, socket) do
    if connected?(socket) do
      # Subscribe to broker's agent events
      BrokerConsole.subscribe(broker_id, :agents)
      send(self(), {:load_data, broker_id})
    end

    socket =
      socket
      |> assign(:broker_id, broker_id)
      |> assign(:loading, true)

    {:noreply, socket}
  end

  # ============================================================================
  # Event Handlers - Data Loading
  # ============================================================================

  @impl true
  def handle_info({:load_data, broker_id}, socket) do
    case Brokers.get_broker(broker_id) do
      nil ->
        socket =
          socket
          |> put_flash(:error, "Broker not found")
          |> push_navigate(to: ~p"/broker/dashboard")

        {:noreply, socket}

      broker ->
        load_agents_and_invitations(socket, broker)
    end
  end

  defp load_agents_and_invitations(socket, broker) do
    broker_id = broker.id
    status_filter = socket.assigns.status_filter
    search_query = socket.assigns.search_query

    # Load agents with filters
    agents =
      if search_query != "" do
        Agents.search_agents(broker_id, search_query)
      else
        Agents.list_agents_for_broker(broker_id, status: status_filter, limit: 100)
      end

    # Load pending invitations
    invitations = AgentInvitations.get_pending_invitations(broker_id)

    # Get stats
    agent_stats = %{
      total: Agents.count_agents_for_broker(broker_id),
      active: Agents.count_agents_for_broker(broker_id, status: :active),
      pending_kyc: Agents.count_agents_for_broker(broker_id, status: :pending_kyc),
      suspended: Agents.count_agents_for_broker(broker_id, status: :suspended)
    }

    invitation_stats = AgentInvitations.get_invitation_stats(broker_id)

    socket =
      socket
      |> assign(:broker, broker)
      |> assign(:agents, agents)
      |> assign(:invitations, invitations)
      |> assign(:total_agents, agent_stats.total)
      |> assign(:agent_stats, agent_stats)
      |> assign(:invitation_stats, invitation_stats)
      |> assign(:loading, false)

    {:noreply, socket}
  end

  # ============================================================================
  # Event Handlers - Real-time Updates
  # ============================================================================

  @impl true
  def handle_info({:new_agent, _agent}, socket) do
    send(self(), {:load_data, socket.assigns.broker_id})
    {:noreply, socket}
  end

  @impl true
  def handle_info({:agent_updated, _agent}, socket) do
    send(self(), {:load_data, socket.assigns.broker_id})
    {:noreply, socket}
  end

  # ============================================================================
  # Event Handlers - User Interactions
  # ============================================================================

  @impl true
  def handle_event("search", %{"search" => %{"query" => query}}, socket) do
    socket =
      socket
      |> assign(:search_query, query)
      |> assign(:loading, true)

    send(self(), {:load_data, socket.assigns.broker_id})
    {:noreply, socket}
  end

  @impl true
  def handle_event("filter_status", %{"status" => status}, socket) do
    status_filter = if status == "", do: nil, else: String.to_existing_atom(status)

    socket =
      socket
      |> assign(:status_filter, status_filter)
      |> assign(:loading, true)

    send(self(), {:load_data, socket.assigns.broker_id})
    {:noreply, socket}
  end

  @impl true
  def handle_event("switch_view", %{"view" => view}, socket) do
    view_mode = String.to_existing_atom(view)
    {:noreply, assign(socket, :view_mode, view_mode)}
  end

  @impl true
  def handle_event("open_invite_modal", _params, socket) do
    {:noreply, assign(socket, :show_invite_modal, true)}
  end

  @impl true
  def handle_event("close_invite_modal", _params, socket) do
    socket =
      socket
      |> assign(:show_invite_modal, false)
      |> assign(:invite_form, to_form(invite_changeset()))

    {:noreply, socket}
  end

  @impl true
  def handle_event("validate_invite", %{"invite" => invite_params}, socket) do
    changeset =
      invite_changeset(invite_params)
      |> Map.put(:action, :validate)

    {:noreply, assign(socket, :invite_form, to_form(changeset))}
  end

  @impl true
  def handle_event("send_invite", %{"invite" => invite_params}, socket) do
    broker_id = socket.assigns.broker_id

    case AgentInvitations.create_invitation(broker_id, atomize_keys(invite_params)) do
      {:ok, _invitation} ->
        socket =
          socket
          |> put_flash(:info, "Invitation sent successfully!")
          |> assign(:show_invite_modal, false)
          |> assign(:invite_form, to_form(invite_changeset()))
          |> assign(:loading, true)

        send(self(), {:load_data, broker_id})
        {:noreply, socket}

      {:error, changeset} ->
        {:noreply, assign(socket, :invite_form, to_form(changeset))}
    end
  end

  @impl true
  def handle_event("resend_invitation", %{"id" => invitation_id}, socket) do
    invitation = AgentInvitations.get_invitation!(invitation_id)

    case AgentInvitations.resend_invitation(invitation) do
      {:ok, _invitation} ->
        socket =
          socket
          |> put_flash(:info, "Invitation resent successfully!")
          |> assign(:loading, true)

        send(self(), {:load_data, socket.assigns.broker_id})
        {:noreply, socket}

      {:error, _changeset} ->
        {:noreply, put_flash(socket, :error, "Failed to resend invitation")}
    end
  end

  @impl true
  def handle_event("revoke_invitation", %{"id" => invitation_id}, socket) do
    invitation = AgentInvitations.get_invitation!(invitation_id)

    case AgentInvitations.revoke_invitation(invitation, "Revoked by broker") do
      {:ok, _invitation} ->
        socket =
          socket
          |> put_flash(:info, "Invitation revoked")
          |> assign(:loading, true)

        send(self(), {:load_data, socket.assigns.broker_id})
        {:noreply, socket}

      {:error, _changeset} ->
        {:noreply, put_flash(socket, :error, "Failed to revoke invitation")}
    end
  end

  @impl true
  def handle_event("activate_agent", %{"id" => agent_id}, socket) do
    agent = Agents.get_agent!(agent_id)

    case Agents.activate_agent(agent) do
      {:ok, _agent} ->
        socket =
          socket
          |> put_flash(:info, "Agent activated successfully!")
          |> assign(:loading, true)

        send(self(), {:load_data, socket.assigns.broker_id})
        {:noreply, socket}

      {:error, _changeset} ->
        {:noreply, put_flash(socket, :error, "Failed to activate agent")}
    end
  end

  @impl true
  def handle_event("suspend_agent", %{"id" => agent_id}, socket) do
    agent = Agents.get_agent!(agent_id)

    case Agents.suspend_agent(agent, "Suspended by broker") do
      {:ok, _agent} ->
        socket =
          socket
          |> put_flash(:info, "Agent suspended")
          |> assign(:loading, true)

        send(self(), {:load_data, socket.assigns.broker_id})
        {:noreply, socket}

      {:error, _changeset} ->
        {:noreply, put_flash(socket, :error, "Failed to suspend agent")}
    end
  end

  @impl true
  def handle_event("reactivate_agent", %{"id" => agent_id}, socket) do
    agent = Agents.get_agent!(agent_id)

    case Agents.reactivate_agent(agent) do
      {:ok, _agent} ->
        socket =
          socket
          |> put_flash(:info, "Agent reactivated!")
          |> assign(:loading, true)

        send(self(), {:load_data, socket.assigns.broker_id})
        {:noreply, socket}

      {:error, _changeset} ->
        {:noreply, put_flash(socket, :error, "Failed to reactivate agent")}
    end
  end

  # ============================================================================
  # Render
  # ============================================================================

  @impl true
  def render(assigns) do
    ~H"""
    <BrokerLayout.console broker={@broker} broker_id={@broker_id} active_page={:agents}>
      <:page_title>Agents</:page_title>
      <:subtitle>
        <%= if @broker do %>
          Manage your agent network
        <% else %>
          Loading...
        <% end %>
      </:subtitle>

      <:actions>
        <button
          phx-click="open_invite_modal"
          class="btn btn-secondary btn-sm gap-2"
        >
          <svg class="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M12 6v6m0 0v6m0-6h6m-6 0H6" />
          </svg>
          Invite Agent
        </button>
      </:actions>

      <:content>
        <%= if @loading do %>
          <.loading_skeleton />
        <% else %>
          <div class="space-y-6">
            <%!-- Stats Overview --%>
            <.stats_overview stats={@agent_stats} invitation_stats={@invitation_stats} />

            <%!-- View Toggle & Filters --%>
            <.filter_bar
              view_mode={@view_mode}
              search_query={@search_query}
              status_filter={@status_filter}
              pending_count={length(@invitations)}
            />

            <%!-- Content based on view mode --%>
            <%= if @view_mode == :agents do %>
              <.agents_list
                agents={@agents}
                broker_id={@broker_id}
                search_query={@search_query}
              />
            <% else %>
              <.invitations_list
                invitations={@invitations}
              />
            <% end %>
          </div>
        <% end %>

        <%!-- Invite Modal --%>
        <.invite_modal
          :if={@show_invite_modal}
          form={@invite_form}
          broker={@broker}
        />
      </:content>
    </BrokerLayout.console>
    """
  end

  # ============================================================================
  # Stats Overview
  # ============================================================================

  defp stats_overview(assigns) do
    ~H"""
    <div class="grid grid-cols-2 md:grid-cols-4 gap-4">
      <.mini_stat_card
        label="Total Agents"
        value={@stats.total}
        icon="users"
        color="secondary"
      />
      <.mini_stat_card
        label="Active"
        value={@stats.active}
        icon="check"
        color="success"
      />
      <.mini_stat_card
        label="Pending KYC"
        value={@stats.pending_kyc}
        icon="clock"
        color="warning"
      />
      <.mini_stat_card
        label="Pending Invites"
        value={@invitation_stats.pending}
        icon="mail"
        color="info"
      />
    </div>
    """
  end

  attr :label, :string, required: true
  attr :value, :any, required: true
  attr :icon, :string, required: true
  attr :color, :string, default: "secondary"

  defp mini_stat_card(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow-sm border border-base-content/5">
      <div class="card-body p-4">
        <div class="flex items-center gap-3">
          <div class={"w-10 h-10 rounded-lg bg-#{@color}/10 flex items-center justify-center"}>
            <.mini_stat_icon name={@icon} class={"w-5 h-5 text-#{@color}"} />
          </div>
          <div>
            <p class="text-2xl font-bold text-base-content">{@value}</p>
            <p class="text-xs text-base-content/60">{@label}</p>
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp mini_stat_icon(%{name: "users"} = assigns) do
    ~H"""
    <svg class={@class} fill="none" stroke="currentColor" viewBox="0 0 24 24">
      <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M17 20h5v-2a3 3 0 00-5.356-1.857M17 20H7m10 0v-2c0-.656-.126-1.283-.356-1.857M7 20H2v-2a3 3 0 015.356-1.857M7 20v-2c0-.656.126-1.283.356-1.857m0 0a5.002 5.002 0 019.288 0M15 7a3 3 0 11-6 0 3 3 0 016 0z" />
    </svg>
    """
  end

  defp mini_stat_icon(%{name: "check"} = assigns) do
    ~H"""
    <svg class={@class} fill="none" stroke="currentColor" viewBox="0 0 24 24">
      <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M9 12l2 2 4-4m6 2a9 9 0 11-18 0 9 9 0 0118 0z" />
    </svg>
    """
  end

  defp mini_stat_icon(%{name: "clock"} = assigns) do
    ~H"""
    <svg class={@class} fill="none" stroke="currentColor" viewBox="0 0 24 24">
      <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M12 8v4l3 3m6-3a9 9 0 11-18 0 9 9 0 0118 0z" />
    </svg>
    """
  end

  defp mini_stat_icon(%{name: "mail"} = assigns) do
    ~H"""
    <svg class={@class} fill="none" stroke="currentColor" viewBox="0 0 24 24">
      <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M3 8l7.89 5.26a2 2 0 002.22 0L21 8M5 19h14a2 2 0 002-2V7a2 2 0 00-2-2H5a2 2 0 00-2 2v10a2 2 0 002 2z" />
    </svg>
    """
  end

  # ============================================================================
  # Filter Bar
  # ============================================================================

  defp filter_bar(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow-sm border border-base-content/5">
      <div class="card-body p-4">
        <div class="flex flex-col md:flex-row gap-4">
          <%!-- View Toggle --%>
          <div class="join">
            <button
              phx-click="switch_view"
              phx-value-view="agents"
              class={"join-item btn btn-sm #{if @view_mode == :agents, do: "btn-active", else: "btn-ghost"}"}
            >
              Agents
            </button>
            <button
              phx-click="switch_view"
              phx-value-view="invitations"
              class={"join-item btn btn-sm #{if @view_mode == :invitations, do: "btn-active", else: "btn-ghost"}"}
            >
              Invitations
              <span :if={@pending_count > 0} class="badge badge-info badge-xs ml-1">{@pending_count}</span>
            </button>
          </div>

          <%!-- Search --%>
          <form phx-change="search" phx-submit="search" class="flex-1">
            <div class="relative">
              <input
                type="text"
                name="search[query]"
                value={@search_query}
                placeholder="Search by name, phone, or code..."
                class="input input-bordered input-sm w-full pl-10"
                phx-debounce="300"
              />
              <svg class="absolute left-3 top-1/2 -translate-y-1/2 w-4 h-4 text-base-content/40" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M21 21l-6-6m2-5a7 7 0 11-14 0 7 7 0 0114 0z" />
              </svg>
            </div>
          </form>

          <%!-- Status Filter --%>
          <select
            phx-change="filter_status"
            name="status"
            class="select select-bordered select-sm w-full md:w-auto"
          >
            <option value="" selected={@status_filter == nil}>All Statuses</option>
            <option value="active" selected={@status_filter == :active}>Active</option>
            <option value="pending_kyc" selected={@status_filter == :pending_kyc}>Pending KYC</option>
            <option value="suspended" selected={@status_filter == :suspended}>Suspended</option>
          </select>
        </div>
      </div>
    </div>
    """
  end

  # ============================================================================
  # Agents List
  # ============================================================================

  defp agents_list(assigns) do
    ~H"""
    <%= if Enum.empty?(@agents) do %>
      <.empty_agents_state search_query={@search_query} />
    <% else %>
      <div class="card bg-base-100 shadow-lg border border-base-content/5 overflow-hidden">
        <div class="overflow-x-auto">
          <table class="table table-zebra">
            <thead>
              <tr class="bg-base-200/50">
                <th>Agent</th>
                <th>Contact</th>
                <th>Commission Rate</th>
                <th>Status</th>
                <th>Joined</th>
                <th></th>
              </tr>
            </thead>
            <tbody>
              <%= for agent <- @agents do %>
                <tr class="hover:bg-base-200/30 transition-colors">
                  <td>
                    <div class="flex items-center gap-3">
                      <div class="w-10 h-10 rounded-full bg-gradient-to-br from-secondary/20 to-secondary/30 flex items-center justify-center text-secondary font-semibold text-sm">
                        {get_initials(agent)}
                      </div>
                      <div>
                        <div class="font-medium">
                          {agent.first_name} {agent.last_name}
                        </div>
                        <div class="text-xs text-base-content/50">
                          {agent.agent_code}
                        </div>
                      </div>
                    </div>
                  </td>
                  <td>
                    <div class="text-sm">{agent.phone}</div>
                    <div class="text-xs text-base-content/50">{agent.email || "—"}</div>
                  </td>
                  <td>
                    <span class="font-medium text-secondary">
                      {format_commission_rate(agent.commission_rate)}%
                    </span>
                  </td>
                  <td>
                    <.agent_status_badge status={agent.status} />
                  </td>
                  <td>
                    <span class="text-sm text-base-content/60">
                      {format_date(agent.inserted_at)}
                    </span>
                  </td>
                  <td>
                    <.agent_actions agent={agent} broker_id={@broker_id} />
                  </td>
                </tr>
              <% end %>
            </tbody>
          </table>
        </div>
      </div>
    <% end %>
    """
  end

  defp agent_actions(assigns) do
    ~H"""
    <div class="dropdown dropdown-end">
      <label tabindex="0" class="btn btn-ghost btn-sm btn-square">
        <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
          <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M12 5v.01M12 12v.01M12 19v.01M12 6a1 1 0 110-2 1 1 0 010 2zm0 7a1 1 0 110-2 1 1 0 010 2zm0 7a1 1 0 110-2 1 1 0 010 2z" />
        </svg>
      </label>
      <ul tabindex="0" class="dropdown-content z-[1] menu p-2 shadow-lg bg-base-100 rounded-box w-48 border border-base-content/10">
        <li>
          <a href={~p"/broker/agents/#{@broker_id}/#{@agent.id}"} class="gap-2">
            <svg class="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24">
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M15 12a3 3 0 11-6 0 3 3 0 016 0z" />
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M2.458 12C3.732 7.943 7.523 5 12 5c4.478 0 8.268 2.943 9.542 7-1.274 4.057-5.064 7-9.542 7-4.477 0-8.268-2.943-9.542-7z" />
            </svg>
            View Details
          </a>
        </li>
        <%= if @agent.status == :pending_kyc do %>
          <li>
            <button phx-click="activate_agent" phx-value-id={@agent.id} class="gap-2 text-success">
              <svg class="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M9 12l2 2 4-4m6 2a9 9 0 11-18 0 9 9 0 0118 0z" />
              </svg>
              Activate
            </button>
          </li>
        <% end %>
        <%= if @agent.status == :active do %>
          <li>
            <button phx-click="suspend_agent" phx-value-id={@agent.id} class="gap-2 text-error">
              <svg class="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M18.364 18.364A9 9 0 005.636 5.636m12.728 12.728A9 9 0 015.636 5.636m12.728 12.728L5.636 5.636" />
              </svg>
              Suspend
            </button>
          </li>
        <% end %>
        <%= if @agent.status == :suspended do %>
          <li>
            <button phx-click="reactivate_agent" phx-value-id={@agent.id} class="gap-2 text-success">
              <svg class="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M4 4v5h.582m15.356 2A8.001 8.001 0 004.582 9m0 0H9m11 11v-5h-.581m0 0a8.003 8.003 0 01-15.357-2m15.357 2H15" />
              </svg>
              Reactivate
            </button>
          </li>
        <% end %>
      </ul>
    </div>
    """
  end

  defp agent_status_badge(assigns) do
    ~H"""
    <span class={"badge badge-sm #{agent_status_class(@status)}"}>
      {format_agent_status(@status)}
    </span>
    """
  end

  defp agent_status_class(:active), do: "badge-success"
  defp agent_status_class(:pending_kyc), do: "badge-warning"
  defp agent_status_class(:kyc_submitted), do: "badge-info"
  defp agent_status_class(:kyc_failed), do: "badge-error"
  defp agent_status_class(:suspended), do: "badge-error"
  defp agent_status_class(_), do: "badge-ghost"

  defp format_agent_status(:active), do: "Active"
  defp format_agent_status(:pending_kyc), do: "Pending KYC"
  defp format_agent_status(:kyc_submitted), do: "KYC Submitted"
  defp format_agent_status(:kyc_failed), do: "KYC Failed"
  defp format_agent_status(:suspended), do: "Suspended"
  defp format_agent_status(status), do: status |> to_string() |> String.capitalize()

  # ============================================================================
  # Invitations List
  # ============================================================================

  defp invitations_list(assigns) do
    ~H"""
    <%= if Enum.empty?(@invitations) do %>
      <.empty_invitations_state />
    <% else %>
      <div class="card bg-base-100 shadow-lg border border-base-content/5 overflow-hidden">
        <div class="overflow-x-auto">
          <table class="table table-zebra">
            <thead>
              <tr class="bg-base-200/50">
                <th>Invitee</th>
                <th>Contact</th>
                <th>Commission Rate</th>
                <th>Sent</th>
                <th>Expires</th>
                <th></th>
              </tr>
            </thead>
            <tbody>
              <%= for invitation <- @invitations do %>
                <tr class="hover:bg-base-200/30 transition-colors">
                  <td>
                    <div class="flex items-center gap-3">
                      <div class="w-10 h-10 rounded-full bg-gradient-to-br from-info/20 to-info/30 flex items-center justify-center text-info font-semibold text-sm">
                        {get_invitation_initials(invitation)}
                      </div>
                      <div>
                        <div class="font-medium">
                          {invitation.first_name} {invitation.last_name}
                        </div>
                        <span class="badge badge-info badge-xs">Pending</span>
                      </div>
                    </div>
                  </td>
                  <td>
                    <div class="text-sm">{invitation.phone}</div>
                    <div class="text-xs text-base-content/50">{invitation.email || "—"}</div>
                  </td>
                  <td>
                    <span class="font-medium text-secondary">
                      {format_commission_rate(invitation.commission_rate)}%
                    </span>
                  </td>
                  <td>
                    <span class="text-sm text-base-content/60">
                      {format_date(invitation.sent_at || invitation.inserted_at)}
                    </span>
                  </td>
                  <td>
                    <span class={"text-sm #{if invitation_expired?(invitation), do: "text-error", else: "text-base-content/60"}"}>
                      {format_date(invitation.expires_at)}
                    </span>
                  </td>
                  <td>
                    <div class="flex items-center gap-2">
                      <button
                        phx-click="resend_invitation"
                        phx-value-id={invitation.id}
                        class="btn btn-ghost btn-sm btn-square tooltip"
                        data-tip="Resend"
                      >
                        <svg class="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                          <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M4 4v5h.582m15.356 2A8.001 8.001 0 004.582 9m0 0H9m11 11v-5h-.581m0 0a8.003 8.003 0 01-15.357-2m15.357 2H15" />
                        </svg>
                      </button>
                      <button
                        phx-click="revoke_invitation"
                        phx-value-id={invitation.id}
                        class="btn btn-ghost btn-sm btn-square tooltip text-error"
                        data-tip="Revoke"
                      >
                        <svg class="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                          <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M6 18L18 6M6 6l12 12" />
                        </svg>
                      </button>
                    </div>
                  </td>
                </tr>
              <% end %>
            </tbody>
          </table>
        </div>
      </div>
    <% end %>
    """
  end

  # ============================================================================
  # Invite Modal
  # ============================================================================

  defp invite_modal(assigns) do
    ~H"""
    <div class="modal modal-open">
      <div class="modal-box">
        <button
          phx-click="close_invite_modal"
          class="btn btn-sm btn-circle btn-ghost absolute right-2 top-2"
        >
          ✕
        </button>

        <h3 class="font-bold text-lg mb-4">Invite New Agent</h3>
        <p class="text-sm text-base-content/60 mb-6">
          Send an invitation to a potential agent. They will receive instructions to complete their registration.
        </p>

        <.form for={@form} phx-change="validate_invite" phx-submit="send_invite" class="space-y-4">
          <div class="grid grid-cols-2 gap-4">
            <div class="form-control">
              <label class="label">
                <span class="label-text">First Name</span>
              </label>
              <input
                type="text"
                name="invite[first_name]"
                value={@form[:first_name].value}
                class={"input input-bordered #{if @form[:first_name].errors != [], do: "input-error"}"}
                placeholder="John"
                required
              />
              <.form_error field={@form[:first_name]} />
            </div>

            <div class="form-control">
              <label class="label">
                <span class="label-text">Last Name</span>
              </label>
              <input
                type="text"
                name="invite[last_name]"
                value={@form[:last_name].value}
                class={"input input-bordered #{if @form[:last_name].errors != [], do: "input-error"}"}
                placeholder="Doe"
                required
              />
              <.form_error field={@form[:last_name]} />
            </div>
          </div>

          <div class="form-control">
            <label class="label">
              <span class="label-text">Phone Number</span>
            </label>
            <input
              type="tel"
              name="invite[phone]"
              value={@form[:phone].value}
              class={"input input-bordered #{if @form[:phone].errors != [], do: "input-error"}"}
              placeholder="+233 XX XXX XXXX"
              required
            />
            <.form_error field={@form[:phone]} />
            <label class="label">
              <span class="label-text-alt text-base-content/50">Ghana or Nigeria format</span>
            </label>
          </div>

          <div class="form-control">
            <label class="label">
              <span class="label-text">Email (Optional)</span>
            </label>
            <input
              type="email"
              name="invite[email]"
              value={@form[:email].value}
              class={"input input-bordered #{if @form[:email].errors != [], do: "input-error"}"}
              placeholder="john.doe@example.com"
            />
            <.form_error field={@form[:email]} />
          </div>

          <div class="form-control">
            <label class="label">
              <span class="label-text">Commission Rate</span>
            </label>
            <div class="join">
              <input
                type="number"
                name="invite[commission_rate]"
                value={@form[:commission_rate].value || "15.00"}
                min="0"
                max="50"
                step="0.01"
                class={"input input-bordered join-item w-full #{if @form[:commission_rate].errors != [], do: "input-error"}"}
              />
              <span class="btn btn-disabled join-item">%</span>
            </div>
            <.form_error field={@form[:commission_rate]} />
            <label class="label">
              <span class="label-text-alt text-base-content/50">Percentage of policy premium</span>
            </label>
          </div>

          <div class="modal-action">
            <button type="button" phx-click="close_invite_modal" class="btn btn-ghost">
              Cancel
            </button>
            <button type="submit" class="btn btn-secondary">
              <svg class="w-4 h-4 mr-2" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M3 8l7.89 5.26a2 2 0 002.22 0L21 8M5 19h14a2 2 0 002-2V7a2 2 0 00-2-2H5a2 2 0 00-2 2v10a2 2 0 002 2z" />
              </svg>
              Send Invitation
            </button>
          </div>
        </.form>
      </div>
      <div class="modal-backdrop bg-black/50" phx-click="close_invite_modal"></div>
    </div>
    """
  end

  defp form_error(assigns) do
    ~H"""
    <%= if @field.errors != [] do %>
      <label class="label">
        <span class="label-text-alt text-error">
          {format_error(@field.errors |> List.first())}
        </span>
      </label>
    <% end %>
    """
  end

  # ============================================================================
  # Empty States
  # ============================================================================

  defp empty_agents_state(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow-lg border border-base-content/5">
      <div class="card-body text-center py-12">
        <div class="w-20 h-20 rounded-full bg-base-200 flex items-center justify-center mx-auto mb-4">
          <svg class="w-10 h-10 text-base-content/30" fill="none" stroke="currentColor" viewBox="0 0 24 24">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M17 20h5v-2a3 3 0 00-5.356-1.857M17 20H7m10 0v-2c0-.656-.126-1.283-.356-1.857M7 20H2v-2a3 3 0 015.356-1.857M7 20v-2c0-.656.126-1.283.356-1.857m0 0a5.002 5.002 0 019.288 0M15 7a3 3 0 11-6 0 3 3 0 016 0z" />
          </svg>
        </div>
        <%= if @search_query != "" do %>
          <h3 class="text-lg font-semibold text-base-content mb-2">No agents found</h3>
          <p class="text-base-content/60">No agents match your search criteria.</p>
        <% else %>
          <h3 class="text-lg font-semibold text-base-content mb-2">No agents yet</h3>
          <p class="text-base-content/60 mb-6">Start building your agent network by sending invitations.</p>
          <button phx-click="open_invite_modal" class="btn btn-secondary">
            <svg class="w-5 h-5 mr-2" fill="none" stroke="currentColor" viewBox="0 0 24 24">
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M12 6v6m0 0v6m0-6h6m-6 0H6" />
            </svg>
            Invite Your First Agent
          </button>
        <% end %>
      </div>
    </div>
    """
  end

  defp empty_invitations_state(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow-lg border border-base-content/5">
      <div class="card-body text-center py-12">
        <div class="w-20 h-20 rounded-full bg-base-200 flex items-center justify-center mx-auto mb-4">
          <svg class="w-10 h-10 text-base-content/30" fill="none" stroke="currentColor" viewBox="0 0 24 24">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M3 8l7.89 5.26a2 2 0 002.22 0L21 8M5 19h14a2 2 0 002-2V7a2 2 0 00-2-2H5a2 2 0 00-2 2v10a2 2 0 002 2z" />
          </svg>
        </div>
        <h3 class="text-lg font-semibold text-base-content mb-2">No pending invitations</h3>
        <p class="text-base-content/60 mb-6">All invitations have been accepted or expired.</p>
        <button phx-click="open_invite_modal" class="btn btn-secondary">
          <svg class="w-5 h-5 mr-2" fill="none" stroke="currentColor" viewBox="0 0 24 24">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M12 6v6m0 0v6m0-6h6m-6 0H6" />
          </svg>
          Send New Invitation
        </button>
      </div>
    </div>
    """
  end

  # ============================================================================
  # Loading State
  # ============================================================================

  defp loading_skeleton(assigns) do
    ~H"""
    <div class="space-y-6 animate-pulse">
      <%!-- Stats skeleton --%>
      <div class="grid grid-cols-2 md:grid-cols-4 gap-4">
        <%= for _ <- 1..4 do %>
          <div class="card bg-base-100 shadow-sm border border-base-content/5">
            <div class="card-body p-4">
              <div class="flex items-center gap-3">
                <div class="w-10 h-10 rounded-lg bg-base-300"></div>
                <div class="space-y-2">
                  <div class="h-6 bg-base-300 rounded w-12"></div>
                  <div class="h-3 bg-base-300 rounded w-16"></div>
                </div>
              </div>
            </div>
          </div>
        <% end %>
      </div>

      <%!-- Filter bar skeleton --%>
      <div class="card bg-base-100 shadow-sm border border-base-content/5">
        <div class="card-body p-4">
          <div class="flex gap-4">
            <div class="h-8 bg-base-300 rounded w-32"></div>
            <div class="h-8 bg-base-300 rounded flex-1"></div>
            <div class="h-8 bg-base-300 rounded w-40"></div>
          </div>
        </div>
      </div>

      <%!-- Table skeleton --%>
      <div class="card bg-base-100 shadow-lg border border-base-content/5">
        <div class="p-4 space-y-4">
          <%= for _ <- 1..5 do %>
            <div class="flex items-center gap-4">
              <div class="w-10 h-10 rounded-full bg-base-300"></div>
              <div class="flex-1 space-y-2">
                <div class="h-4 bg-base-300 rounded w-1/3"></div>
                <div class="h-3 bg-base-300 rounded w-1/4"></div>
              </div>
              <div class="h-4 bg-base-300 rounded w-20"></div>
              <div class="h-6 bg-base-300 rounded w-16"></div>
            </div>
          <% end %>
        </div>
      </div>
    </div>
    """
  end

  # ============================================================================
  # Helpers
  # ============================================================================

  defp invite_changeset(params \\ %{}) do
    types = %{
      first_name: :string,
      last_name: :string,
      phone: :string,
      email: :string,
      commission_rate: :decimal
    }

    {%{commission_rate: Decimal.new("15.00")}, types}
    |> Ecto.Changeset.cast(params, Map.keys(types))
    |> Ecto.Changeset.validate_required([:first_name, :last_name, :phone])
    |> Ecto.Changeset.validate_format(:email, ~r/@/, message: "must be a valid email")
    |> Ecto.Changeset.validate_number(:commission_rate,
      greater_than_or_equal_to: 0,
      less_than_or_equal_to: 50
    )
  end

  defp atomize_keys(params) do
    params
    |> Enum.map(fn {k, v} -> {String.to_existing_atom(k), v} end)
    |> Enum.into(%{})
  rescue
    _ -> params
  end

  defp get_initials(agent) do
    first = String.slice(agent.first_name || "", 0, 1)
    last = String.slice(agent.last_name || "", 0, 1)
    String.upcase("#{first}#{last}")
  end

  defp get_invitation_initials(invitation) do
    first = String.slice(invitation.first_name || "", 0, 1)
    last = String.slice(invitation.last_name || "", 0, 1)
    String.upcase("#{first}#{last}")
  end

  defp format_commission_rate(nil), do: "15.00"

  defp format_commission_rate(rate) when is_struct(rate, Decimal) do
    Decimal.round(rate, 2) |> Decimal.to_string()
  end

  defp format_commission_rate(rate), do: "#{rate}"

  defp format_date(nil), do: "—"

  defp format_date(datetime) do
    Calendar.strftime(datetime, "%b %d, %Y")
  end

  defp invitation_expired?(invitation) do
    case invitation.expires_at do
      nil -> false
      expires_at -> DateTime.compare(expires_at, DateTime.utc_now()) == :lt
    end
  end

  defp format_error({msg, opts}) do
    Enum.reduce(opts, msg, fn {key, value}, acc ->
      String.replace(acc, "%{#{key}}", fn _ -> to_string(value) end)
    end)
  end

  defp format_error(msg) when is_binary(msg), do: msg
  defp format_error(_), do: "Invalid value"
end
