defmodule InsurLedgerWeb.BrokerConsole.AgentDetailLive do
  @moduledoc """
  LiveView for agent detail page in the broker console.

  Shows comprehensive agent information including:
  - Profile and contact details
  - Performance statistics (policies, commissions)
  - KYC status and verification details
  - Commission earnings breakdown
  - Recent policies
  - Recent commissions
  - Actions: update commission rate, suspend/activate
  """
  use InsurLedgerWeb, :live_view

  alias InsurLedger.BrokerConsole
  alias InsurLedger.Insurance.{Agents, Commissions, Policies}
  alias InsurLedgerWeb.BrokerLayout

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> assign(:loading, true)
      |> assign(:agent, nil)
      |> assign(:broker_id, nil)
      |> assign(:agent_id, nil)
      |> assign(:stats, nil)
      |> assign(:balance, nil)
      |> assign(:commission_totals, nil)
      |> assign(:recent_policies, [])
      |> assign(:recent_commissions, [])
      |> assign(:show_rate_modal, false)
      |> assign(:show_suspend_modal, false)
      |> assign(:rate_form, to_form(%{"commission_rate" => "15.00"}))
      |> assign(:suspend_form, to_form(%{"reason" => ""}))

    {:ok, socket}
  end

  @impl true
  def handle_params(%{"broker_id" => broker_id, "agent_id" => agent_id}, _uri, socket) do
    if connected?(socket) do
      BrokerConsole.subscribe(broker_id, :agents)
      BrokerConsole.subscribe(broker_id, :commissions)
      BrokerConsole.subscribe(broker_id, :policies)
      send(self(), {:load_data, broker_id, agent_id})
    end

    {:noreply,
     socket
     |> assign(:broker_id, broker_id)
     |> assign(:agent_id, agent_id)}
  end

  @impl true
  def handle_info({:load_data, broker_id, agent_id}, socket) do
    case load_agent_data(broker_id, agent_id) do
      {:ok, data} ->
        {:noreply,
         socket
         |> assign(:loading, false)
         |> assign(:agent, data.agent)
         |> assign(:stats, data.stats)
         |> assign(:balance, data.balance)
         |> assign(:commission_totals, data.commission_totals)
         |> assign(:recent_policies, data.recent_policies)
         |> assign(:recent_commissions, data.recent_commissions)
         |> assign(:rate_form, to_form(%{"commission_rate" => Decimal.to_string(data.agent.commission_rate)}))}

      {:error, :not_found} ->
        {:noreply,
         socket
         |> put_flash(:error, "Agent not found")
         |> push_navigate(to: ~p"/broker/agents/#{broker_id}")}

      {:error, :unauthorized} ->
        {:noreply,
         socket
         |> put_flash(:error, "You don't have access to this agent")
         |> push_navigate(to: ~p"/broker/agents/#{broker_id}")}
    end
  end

  # Real-time updates
  def handle_info({:agent_updated, agent}, socket) do
    if agent.id == socket.assigns.agent_id do
      {:noreply,
       socket
       |> assign(:agent, agent)
       |> put_flash(:info, "Agent information updated")}
    else
      {:noreply, socket}
    end
  end

  def handle_info({:new_commission, _commission}, socket) do
    # Reload commission data
    send(self(), {:reload_commissions})
    {:noreply, socket}
  end

  def handle_info({:reload_commissions}, socket) do
    if socket.assigns.agent do
      agent = socket.assigns.agent
      commission_totals = Commissions.get_commission_totals(:agent, agent.id)
      recent_commissions = Commissions.list_commissions_for_recipient(:agent, agent.id, limit: 10)

      {:noreply,
       socket
       |> assign(:commission_totals, commission_totals)
       |> assign(:recent_commissions, recent_commissions)}
    else
      {:noreply, socket}
    end
  end

  def handle_info(_msg, socket), do: {:noreply, socket}

  # ============================================================================
  # Event Handlers
  # ============================================================================

  @impl true
  def handle_event("open_rate_modal", _params, socket) do
    rate = socket.assigns.agent.commission_rate |> Decimal.to_string()
    {:noreply,
     socket
     |> assign(:show_rate_modal, true)
     |> assign(:rate_form, to_form(%{"commission_rate" => rate}))}
  end

  def handle_event("close_rate_modal", _params, socket) do
    {:noreply, assign(socket, :show_rate_modal, false)}
  end

  def handle_event("update_rate", %{"commission_rate" => rate_str}, socket) do
    agent = socket.assigns.agent

    case Decimal.parse(rate_str) do
      {rate, ""} ->
        case Agents.update_commission_rate(agent, rate) do
          {:ok, updated_agent} ->
            {:noreply,
             socket
             |> assign(:agent, updated_agent)
             |> assign(:show_rate_modal, false)
             |> put_flash(:info, "Commission rate updated to #{rate_str}%")}

          {:error, changeset} ->
            {:noreply,
             socket
             |> assign(:rate_form, to_form(Ecto.Changeset.change(%{}, %{commission_rate: rate_str})))
             |> put_flash(:error, "Failed to update rate: #{inspect(changeset.errors)}")}
        end

      :error ->
        {:noreply, put_flash(socket, :error, "Invalid rate format")}
    end
  end

  def handle_event("open_suspend_modal", _params, socket) do
    {:noreply,
     socket
     |> assign(:show_suspend_modal, true)
     |> assign(:suspend_form, to_form(%{"reason" => ""}))}
  end

  def handle_event("close_suspend_modal", _params, socket) do
    {:noreply, assign(socket, :show_suspend_modal, false)}
  end

  def handle_event("suspend_agent", %{"reason" => reason}, socket) do
    agent = socket.assigns.agent

    case Agents.suspend_agent(agent, reason) do
      {:ok, updated_agent} ->
        {:noreply,
         socket
         |> assign(:agent, updated_agent)
         |> assign(:show_suspend_modal, false)
         |> put_flash(:info, "Agent suspended successfully")}

      {:error, changeset} ->
        {:noreply,
         socket
         |> put_flash(:error, "Failed to suspend agent: #{inspect(changeset.errors)}")}
    end
  end

  def handle_event("activate_agent", _params, socket) do
    agent = socket.assigns.agent

    case Agents.activate_agent(agent) do
      {:ok, updated_agent} ->
        {:noreply,
         socket
         |> assign(:agent, updated_agent)
         |> put_flash(:info, "Agent activated successfully")}

      {:error, changeset} ->
        {:noreply, put_flash(socket, :error, "Failed to activate agent: #{inspect(changeset.errors)}")}
    end
  end

  def handle_event("reactivate_agent", _params, socket) do
    agent = socket.assigns.agent

    case Agents.reactivate_agent(agent) do
      {:ok, updated_agent} ->
        {:noreply,
         socket
         |> assign(:agent, updated_agent)
         |> put_flash(:info, "Agent reactivated successfully")}

      {:error, changeset} ->
        {:noreply, put_flash(socket, :error, "Failed to reactivate agent: #{inspect(changeset.errors)}")}
    end
  end

  # ============================================================================
  # Data Loading
  # ============================================================================

  defp load_agent_data(broker_id, agent_id) do
    case Agents.get_agent(agent_id) do
      nil ->
        {:error, :not_found}

      agent ->
        # Verify agent belongs to this broker
        if agent.broker_id == broker_id do
          stats = Agents.get_agent_stats(agent)
          balance = get_balance(agent)
          commission_totals = Commissions.get_commission_totals(:agent, agent.id)
          recent_policies = Policies.list_policies_for_agent(agent.id, limit: 10)
          recent_commissions = Commissions.list_commissions_for_recipient(:agent, agent.id, limit: 10)

          {:ok,
           %{
             agent: agent,
             stats: stats,
             balance: balance,
             commission_totals: commission_totals,
             recent_policies: recent_policies,
             recent_commissions: recent_commissions
           }}
        else
          {:error, :unauthorized}
        end
    end
  end

  defp get_balance(agent) do
    case Agents.get_agent_balance(agent) do
      {:ok, balance} -> balance
      {:error, _} -> Decimal.new(0)
    end
  end

  # ============================================================================
  # Render
  # ============================================================================

  @impl true
  def render(assigns) do
    ~H"""
    <BrokerLayout.console broker_id={@broker_id} active_page={:agents}>
      <:page_title>Agent Details</:page_title>
      <:subtitle>View and manage agent information</:subtitle>
      <:actions>
        <.link
          navigate={~p"/broker/agents/#{@broker_id}"}
          class="btn btn-ghost btn-sm gap-2"
        >
          <svg xmlns="http://www.w3.org/2000/svg" class="h-4 w-4" fill="none" viewBox="0 0 24 24" stroke="currentColor">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M10 19l-7-7m0 0l7-7m-7 7h18" />
          </svg>
          Back to Agents
        </.link>
      </:actions>
      <:content>
        <%= if @loading do %>
          <.loading_skeleton />
        <% else %>
          <%= if @agent do %>
            <div class="space-y-6">
              <!-- Agent Header Card -->
              <.agent_header_card agent={@agent} broker_id={@broker_id} />

              <!-- Stats Grid -->
              <.stats_grid stats={@stats} balance={@balance} commission_totals={@commission_totals} agent={@agent} />

              <!-- Main Content Grid -->
              <div class="grid grid-cols-1 lg:grid-cols-3 gap-6">
                <!-- Left Column: Agent Details + KYC -->
                <div class="lg:col-span-1 space-y-6">
                  <.agent_info_card agent={@agent} />
                  <.kyc_status_card agent={@agent} />
                  <.actions_card
                    agent={@agent}
                    on_open_rate_modal="open_rate_modal"
                    on_activate="activate_agent"
                    on_suspend="open_suspend_modal"
                    on_reactivate="reactivate_agent"
                  />
                </div>

                <!-- Right Column: Policies + Commissions -->
                <div class="lg:col-span-2 space-y-6">
                  <.recent_policies_card policies={@recent_policies} agent_id={@agent.id} broker_id={@broker_id} />
                  <.recent_commissions_card commissions={@recent_commissions} />
                </div>
              </div>
            </div>

            <!-- Commission Rate Modal -->
            <.rate_modal
              :if={@show_rate_modal}
              form={@rate_form}
              on_close="close_rate_modal"
              on_submit="update_rate"
            />

            <!-- Suspend Modal -->
            <.suspend_modal
              :if={@show_suspend_modal}
              form={@suspend_form}
              agent={@agent}
              on_close="close_suspend_modal"
              on_submit="suspend_agent"
            />
          <% end %>
        <% end %>
      </:content>
    </BrokerLayout.console>
    """
  end

  # ============================================================================
  # Component Functions
  # ============================================================================

  defp agent_header_card(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow-xl">
      <div class="card-body">
        <div class="flex flex-col md:flex-row md:items-center md:justify-between gap-4">
          <div class="flex items-center gap-4">
            <div class="avatar placeholder">
              <div class="bg-primary text-primary-content rounded-full w-16 h-16">
                <span class="text-2xl font-bold">
                  <%= String.first(@agent.first_name) %><%= String.first(@agent.last_name) %>
                </span>
              </div>
            </div>
            <div>
              <h2 class="text-2xl font-bold">
                <%= @agent.first_name %> <%= @agent.last_name %>
              </h2>
              <p class="text-base-content/70">
                <span class="font-mono text-sm"><%= @agent.agent_code %></span>
              </p>
              <div class="flex items-center gap-2 mt-1">
                <.status_badge status={@agent.status} />
                <.kyc_badge kyc_status={@agent.kyc_status} />
              </div>
            </div>
          </div>
          <div class="flex flex-col items-end gap-2">
            <div class="text-right">
              <p class="text-sm text-base-content/70">Commission Rate</p>
              <p class="text-2xl font-bold text-primary"><%= Decimal.to_string(@agent.commission_rate) %>%</p>
            </div>
            <p class="text-xs text-base-content/50">
              Joined <%= Calendar.strftime(@agent.inserted_at, "%B %d, %Y") %>
            </p>
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp stats_grid(assigns) do
    ~H"""
    <div class="grid grid-cols-2 md:grid-cols-4 gap-4">
      <.stat_card
        title="Total Policies"
        value={@stats.policies_count}
        icon="document-text"
        color="primary"
      />
      <.stat_card
        title="Active Policies"
        value={@stats.active_policies_count}
        icon="check-circle"
        color="success"
      />
      <.stat_card
        title="Commission Balance"
        value={format_currency(@balance, get_currency(@agent))}
        icon="currency-dollar"
        color="info"
      />
      <.stat_card
        title="Total Earned"
        value={format_currency(@commission_totals.total_earned, get_currency(@agent))}
        icon="trending-up"
        color="secondary"
      />
    </div>
    """
  end

  defp stat_card(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow">
      <div class="card-body p-4">
        <div class="flex items-center justify-between">
          <div>
            <p class="text-xs text-base-content/60 uppercase tracking-wide"><%= @title %></p>
            <p class={"text-xl font-bold text-#{@color}"}><%= @value %></p>
          </div>
          <div class={"p-2 rounded-lg bg-#{@color}/10"}>
            <.stat_icon name={@icon} class={"w-6 h-6 text-#{@color}"} />
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp agent_info_card(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow">
      <div class="card-body">
        <h3 class="card-title text-lg">Contact Information</h3>
        <div class="space-y-3 mt-2">
          <div class="flex items-center gap-3">
            <div class="p-2 rounded-lg bg-base-200">
              <svg xmlns="http://www.w3.org/2000/svg" class="h-4 w-4 text-base-content/60" fill="none" viewBox="0 0 24 24" stroke="currentColor">
                <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M3 5a2 2 0 012-2h3.28a1 1 0 01.948.684l1.498 4.493a1 1 0 01-.502 1.21l-2.257 1.13a11.042 11.042 0 005.516 5.516l1.13-2.257a1 1 0 011.21-.502l4.493 1.498a1 1 0 01.684.949V19a2 2 0 01-2 2h-1C9.716 21 3 14.284 3 6V5z" />
              </svg>
            </div>
            <div>
              <p class="text-xs text-base-content/60">Phone</p>
              <p class="font-medium"><%= @agent.phone %></p>
            </div>
          </div>

          <%= if @agent.email do %>
            <div class="flex items-center gap-3">
              <div class="p-2 rounded-lg bg-base-200">
                <svg xmlns="http://www.w3.org/2000/svg" class="h-4 w-4 text-base-content/60" fill="none" viewBox="0 0 24 24" stroke="currentColor">
                  <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M3 8l7.89 5.26a2 2 0 002.22 0L21 8M5 19h14a2 2 0 002-2V7a2 2 0 00-2-2H5a2 2 0 00-2 2v10a2 2 0 002 2z" />
                </svg>
              </div>
              <div>
                <p class="text-xs text-base-content/60">Email</p>
                <p class="font-medium"><%= @agent.email %></p>
              </div>
            </div>
          <% end %>

          <div class="flex items-center gap-3">
            <div class="p-2 rounded-lg bg-base-200">
              <svg xmlns="http://www.w3.org/2000/svg" class="h-4 w-4 text-base-content/60" fill="none" viewBox="0 0 24 24" stroke="currentColor">
                <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M9 12l2 2 4-4m5.618-4.016A11.955 11.955 0 0112 2.944a11.955 11.955 0 01-8.618 3.04A12.02 12.02 0 003 9c0 5.591 3.824 10.29 9 11.622 5.176-1.332 9-6.03 9-11.622 0-1.042-.133-2.052-.382-3.016z" />
              </svg>
            </div>
            <div>
              <p class="text-xs text-base-content/60">Agent Code</p>
              <p class="font-mono font-medium"><%= @agent.agent_code %></p>
            </div>
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp kyc_status_card(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow">
      <div class="card-body">
        <h3 class="card-title text-lg">KYC Verification</h3>
        <div class="mt-2">
          <div class="flex items-center justify-between">
            <span class="text-sm text-base-content/70">Status</span>
            <.kyc_badge kyc_status={@agent.kyc_status} size="md" />
          </div>

          <%= if @agent.kyc_reference do %>
            <div class="mt-3">
              <p class="text-xs text-base-content/60">Reference</p>
              <p class="font-mono text-sm"><%= @agent.kyc_reference %></p>
            </div>
          <% end %>

          <%= if @agent.kyc_status == :pending_kyc do %>
            <div class="mt-4 p-3 bg-warning/10 rounded-lg">
              <p class="text-sm text-warning-content">
                Agent needs to complete KYC verification before they can sell policies.
              </p>
            </div>
          <% end %>

          <%= if @agent.kyc_status == :kyc_failed do %>
            <div class="mt-4 p-3 bg-error/10 rounded-lg">
              <p class="text-sm text-error-content">
                KYC verification failed. Agent can resubmit documents.
              </p>
            </div>
          <% end %>
        </div>
      </div>
    </div>
    """
  end

  defp actions_card(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow">
      <div class="card-body">
        <h3 class="card-title text-lg">Actions</h3>
        <div class="space-y-2 mt-2">
          <button
            phx-click={@on_open_rate_modal}
            class="btn btn-outline btn-sm w-full justify-start gap-2"
          >
            <svg xmlns="http://www.w3.org/2000/svg" class="h-4 w-4" fill="none" viewBox="0 0 24 24" stroke="currentColor">
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M11 5H6a2 2 0 00-2 2v11a2 2 0 002 2h11a2 2 0 002-2v-5m-1.414-9.414a2 2 0 112.828 2.828L11.828 15H9v-2.828l8.586-8.586z" />
            </svg>
            Update Commission Rate
          </button>

          <%= cond do %>
            <% @agent.status == :pending_kyc -> %>
              <button
                phx-click={@on_activate}
                class="btn btn-success btn-sm w-full justify-start gap-2"
              >
                <svg xmlns="http://www.w3.org/2000/svg" class="h-4 w-4" fill="none" viewBox="0 0 24 24" stroke="currentColor">
                  <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M9 12l2 2 4-4m6 2a9 9 0 11-18 0 9 9 0 0118 0z" />
                </svg>
                Activate Agent (Override KYC)
              </button>

            <% @agent.status == :active -> %>
              <button
                phx-click={@on_suspend}
                class="btn btn-warning btn-sm w-full justify-start gap-2"
              >
                <svg xmlns="http://www.w3.org/2000/svg" class="h-4 w-4" fill="none" viewBox="0 0 24 24" stroke="currentColor">
                  <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M18.364 18.364A9 9 0 005.636 5.636m12.728 12.728A9 9 0 015.636 5.636m12.728 12.728L5.636 5.636" />
                </svg>
                Suspend Agent
              </button>

            <% @agent.status == :suspended -> %>
              <button
                phx-click={@on_reactivate}
                class="btn btn-success btn-sm w-full justify-start gap-2"
              >
                <svg xmlns="http://www.w3.org/2000/svg" class="h-4 w-4" fill="none" viewBox="0 0 24 24" stroke="currentColor">
                  <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M4 4v5h.582m15.356 2A8.001 8.001 0 004.582 9m0 0H9m11 11v-5h-.581m0 0a8.003 8.003 0 01-15.357-2m15.357 2H15" />
                </svg>
                Reactivate Agent
              </button>

            <% true -> %>
          <% end %>
        </div>
      </div>
    </div>
    """
  end

  defp recent_policies_card(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow">
      <div class="card-body">
        <div class="flex items-center justify-between mb-4">
          <h3 class="card-title text-lg">Recent Policies</h3>
          <.link
            navigate={~p"/broker/policies/#{@broker_id}?agent_id=#{@agent_id}"}
            class="btn btn-ghost btn-xs"
          >
            View All
          </.link>
        </div>

        <%= if Enum.empty?(@policies) do %>
          <div class="text-center py-8">
            <svg xmlns="http://www.w3.org/2000/svg" class="h-12 w-12 mx-auto text-base-content/30" fill="none" viewBox="0 0 24 24" stroke="currentColor">
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M9 12h6m-6 4h6m2 5H7a2 2 0 01-2-2V5a2 2 0 012-2h5.586a1 1 0 01.707.293l5.414 5.414a1 1 0 01.293.707V19a2 2 0 01-2 2z" />
            </svg>
            <p class="mt-2 text-base-content/50">No policies yet</p>
          </div>
        <% else %>
          <div class="overflow-x-auto">
            <table class="table table-sm">
              <thead>
                <tr>
                  <th>Reference</th>
                  <th>Customer</th>
                  <th>Type</th>
                  <th>Premium</th>
                  <th>Status</th>
                </tr>
              </thead>
              <tbody>
                <%= for policy <- @policies do %>
                  <tr class="hover">
                    <td class="font-mono text-xs"><%= policy.internal_reference %></td>
                    <td><%= policy.customer_name %></td>
                    <td><span class="badge badge-ghost badge-sm"><%= policy.policy_type %></span></td>
                    <td><%= format_currency(policy.premium_amount, policy.currency) %></td>
                    <td><.policy_status_badge status={policy.status} /></td>
                  </tr>
                <% end %>
              </tbody>
            </table>
          </div>
        <% end %>
      </div>
    </div>
    """
  end

  defp recent_commissions_card(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow">
      <div class="card-body">
        <h3 class="card-title text-lg mb-4">Recent Commissions</h3>

        <%= if Enum.empty?(@commissions) do %>
          <div class="text-center py-8">
            <svg xmlns="http://www.w3.org/2000/svg" class="h-12 w-12 mx-auto text-base-content/30" fill="none" viewBox="0 0 24 24" stroke="currentColor">
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M12 8c-1.657 0-3 .895-3 2s1.343 2 3 2 3 .895 3 2-1.343 2-3 2m0-8c1.11 0 2.08.402 2.599 1M12 8V7m0 1v8m0 0v1m0-1c-1.11 0-2.08-.402-2.599-1M21 12a9 9 0 11-18 0 9 9 0 0118 0z" />
            </svg>
            <p class="mt-2 text-base-content/50">No commissions yet</p>
          </div>
        <% else %>
          <div class="overflow-x-auto">
            <table class="table table-sm">
              <thead>
                <tr>
                  <th>Date</th>
                  <th>Amount</th>
                  <th>Rate</th>
                  <th>Status</th>
                </tr>
              </thead>
              <tbody>
                <%= for commission <- @commissions do %>
                  <tr class="hover">
                    <td class="text-sm"><%= format_date(commission.inserted_at) %></td>
                    <td class="font-medium"><%= format_currency(commission.amount, commission.currency) %></td>
                    <td class="text-sm"><%= Decimal.to_string(commission.rate) %>%</td>
                    <td><.commission_status_badge status={commission.status} /></td>
                  </tr>
                <% end %>
              </tbody>
            </table>
          </div>
        <% end %>
      </div>
    </div>
    """
  end

  defp rate_modal(assigns) do
    ~H"""
    <div class="modal modal-open">
      <div class="modal-box">
        <h3 class="font-bold text-lg">Update Commission Rate</h3>
        <p class="py-2 text-base-content/70">Set the commission rate for this agent. Rate must be between 0% and 50%.</p>

        <form phx-submit={@on_submit} class="mt-4">
          <div class="form-control">
            <label class="label">
              <span class="label-text">Commission Rate (%)</span>
            </label>
            <input
              type="number"
              name="commission_rate"
              value={@form[:commission_rate].value}
              step="0.01"
              min="0"
              max="50"
              class="input input-bordered w-full"
              required
            />
          </div>

          <div class="modal-action">
            <button type="button" phx-click={@on_close} class="btn">Cancel</button>
            <button type="submit" class="btn btn-primary">Update Rate</button>
          </div>
        </form>
      </div>
      <div class="modal-backdrop bg-base-300/50" phx-click={@on_close}></div>
    </div>
    """
  end

  defp suspend_modal(assigns) do
    ~H"""
    <div class="modal modal-open">
      <div class="modal-box">
        <h3 class="font-bold text-lg text-warning">Suspend Agent</h3>
        <p class="py-2 text-base-content/70">
          You are about to suspend <strong><%= @agent.first_name %> <%= @agent.last_name %></strong>.
          Suspended agents cannot sell policies.
        </p>

        <form phx-submit={@on_submit} class="mt-4">
          <div class="form-control">
            <label class="label">
              <span class="label-text">Reason for suspension</span>
            </label>
            <textarea
              name="reason"
              value={@form[:reason].value}
              class="textarea textarea-bordered w-full"
              rows="3"
              placeholder="Enter the reason for suspending this agent..."
              required
            ></textarea>
          </div>

          <div class="modal-action">
            <button type="button" phx-click={@on_close} class="btn">Cancel</button>
            <button type="submit" class="btn btn-warning">Suspend Agent</button>
          </div>
        </form>
      </div>
      <div class="modal-backdrop bg-base-300/50" phx-click={@on_close}></div>
    </div>
    """
  end

  defp loading_skeleton(assigns) do
    ~H"""
    <div class="animate-pulse space-y-6">
      <!-- Header skeleton -->
      <div class="card bg-base-100 shadow-xl">
        <div class="card-body">
          <div class="flex items-center gap-4">
            <div class="w-16 h-16 bg-base-300 rounded-full"></div>
            <div class="space-y-2">
              <div class="h-6 bg-base-300 rounded w-48"></div>
              <div class="h-4 bg-base-300 rounded w-32"></div>
            </div>
          </div>
        </div>
      </div>

      <!-- Stats skeleton -->
      <div class="grid grid-cols-2 md:grid-cols-4 gap-4">
        <%= for _ <- 1..4 do %>
          <div class="card bg-base-100 shadow">
            <div class="card-body p-4">
              <div class="h-3 bg-base-300 rounded w-20 mb-2"></div>
              <div class="h-6 bg-base-300 rounded w-16"></div>
            </div>
          </div>
        <% end %>
      </div>

      <!-- Content skeleton -->
      <div class="grid grid-cols-1 lg:grid-cols-3 gap-6">
        <div class="space-y-6">
          <div class="card bg-base-100 shadow h-48"></div>
          <div class="card bg-base-100 shadow h-32"></div>
        </div>
        <div class="lg:col-span-2 space-y-6">
          <div class="card bg-base-100 shadow h-64"></div>
          <div class="card bg-base-100 shadow h-64"></div>
        </div>
      </div>
    </div>
    """
  end

  # ============================================================================
  # Status Badges
  # ============================================================================

  defp status_badge(assigns) do
    badge_class = case assigns.status do
      :active -> "badge-success"
      :suspended -> "badge-error"
      :pending_kyc -> "badge-warning"
      _ -> "badge-ghost"
    end

    assigns = assign(assigns, :badge_class, badge_class)

    ~H"""
    <span class={"badge #{@badge_class} badge-sm gap-1"}>
      <%= status_label(@status) %>
    </span>
    """
  end

  defp kyc_badge(assigns) do
    size = Map.get(assigns, :size, "sm")

    badge_class = case assigns.kyc_status do
      :verified -> "badge-success"
      :kyc_submitted -> "badge-info"
      :kyc_failed -> "badge-error"
      :pending_kyc -> "badge-warning"
      _ -> "badge-ghost"
    end

    size_class = if size == "md", do: "", else: "badge-sm"

    assigns =
      assigns
      |> assign(:badge_class, badge_class)
      |> assign(:size_class, size_class)

    ~H"""
    <span class={"badge #{@badge_class} #{@size_class} gap-1"}>
      <svg xmlns="http://www.w3.org/2000/svg" class="h-3 w-3" fill="none" viewBox="0 0 24 24" stroke="currentColor">
        <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M9 12l2 2 4-4m5.618-4.016A11.955 11.955 0 0112 2.944a11.955 11.955 0 01-8.618 3.04A12.02 12.02 0 003 9c0 5.591 3.824 10.29 9 11.622 5.176-1.332 9-6.03 9-11.622 0-1.042-.133-2.052-.382-3.016z" />
      </svg>
      <%= kyc_label(@kyc_status) %>
    </span>
    """
  end

  defp policy_status_badge(assigns) do
    badge_class = case assigns.status do
      :active -> "badge-success"
      :draft -> "badge-ghost"
      :pending_payment -> "badge-warning"
      :paid -> "badge-info"
      :submitted -> "badge-info"
      :expired -> "badge-neutral"
      :cancelled -> "badge-error"
      :rejected -> "badge-error"
      _ -> "badge-ghost"
    end

    assigns = assign(assigns, :badge_class, badge_class)

    ~H"""
    <span class={"badge #{@badge_class} badge-sm"}>
      <%= policy_status_label(@status) %>
    </span>
    """
  end

  defp commission_status_badge(assigns) do
    badge_class = case assigns.status do
      :pending -> "badge-warning"
      :credited -> "badge-info"
      :settled -> "badge-success"
      :reversed -> "badge-error"
      _ -> "badge-ghost"
    end

    assigns = assign(assigns, :badge_class, badge_class)

    ~H"""
    <span class={"badge #{@badge_class} badge-sm"}>
      <%= commission_status_label(@status) %>
    </span>
    """
  end

  # ============================================================================
  # Helper Components
  # ============================================================================

  defp stat_icon(assigns) do
    # Simple icon component - you might want to replace with a proper icon library
    ~H"""
    <svg xmlns="http://www.w3.org/2000/svg" class={@class} fill="none" viewBox="0 0 24 24" stroke="currentColor">
      <%= case @name do %>
        <% "document-text" -> %>
          <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M9 12h6m-6 4h6m2 5H7a2 2 0 01-2-2V5a2 2 0 012-2h5.586a1 1 0 01.707.293l5.414 5.414a1 1 0 01.293.707V19a2 2 0 01-2 2z" />
        <% "check-circle" -> %>
          <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M9 12l2 2 4-4m6 2a9 9 0 11-18 0 9 9 0 0118 0z" />
        <% "currency-dollar" -> %>
          <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M12 8c-1.657 0-3 .895-3 2s1.343 2 3 2 3 .895 3 2-1.343 2-3 2m0-8c1.11 0 2.08.402 2.599 1M12 8V7m0 1v8m0 0v1m0-1c-1.11 0-2.08-.402-2.599-1M21 12a9 9 0 11-18 0 9 9 0 0118 0z" />
        <% "trending-up" -> %>
          <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M13 7h8m0 0v8m0-8l-8 8-4-4-6 6" />
        <% _ -> %>
          <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M13 16h-1v-4h-1m1-4h.01M21 12a9 9 0 11-18 0 9 9 0 0118 0z" />
      <% end %>
    </svg>
    """
  end

  # ============================================================================
  # Helper Functions
  # ============================================================================

  defp status_label(:active), do: "Active"
  defp status_label(:suspended), do: "Suspended"
  defp status_label(:pending_kyc), do: "Pending KYC"
  defp status_label(status), do: status |> to_string() |> String.replace("_", " ") |> String.capitalize()

  defp kyc_label(:verified), do: "KYC Verified"
  defp kyc_label(:kyc_submitted), do: "KYC Submitted"
  defp kyc_label(:kyc_failed), do: "KYC Failed"
  defp kyc_label(:pending_kyc), do: "KYC Pending"
  defp kyc_label(status), do: status |> to_string() |> String.replace("_", " ") |> String.capitalize()

  defp policy_status_label(status) do
    status |> to_string() |> String.replace("_", " ") |> String.capitalize()
  end

  defp commission_status_label(status) do
    status |> to_string() |> String.capitalize()
  end

  defp get_currency(%{} = agent) do
    # In a real app, you'd get this from the broker's preferred currency
    # For now, default to GHS
    "GHS"
  end

  defp format_currency(nil, _currency), do: "—"
  defp format_currency(amount, currency) when is_integer(amount) do
    # Amount is in smallest currency unit (pesewas/kobo)
    major_units = amount / 100
    symbol = currency_symbol(currency)
    "#{symbol}#{:erlang.float_to_binary(major_units, decimals: 2)}"
  end
  defp format_currency(%Decimal{} = amount, currency) do
    # Decimal amount is already in major units
    symbol = currency_symbol(currency)
    "#{symbol}#{Decimal.to_string(amount)}"
  end
  defp format_currency(amount, currency) when is_float(amount) do
    symbol = currency_symbol(currency)
    "#{symbol}#{:erlang.float_to_binary(amount, decimals: 2)}"
  end

  defp currency_symbol("GHS"), do: "GH₵"
  defp currency_symbol("NGN"), do: "₦"
  defp currency_symbol(_), do: ""

  defp format_date(nil), do: "—"
  defp format_date(%DateTime{} = datetime) do
    Calendar.strftime(datetime, "%b %d, %Y")
  end
  defp format_date(%NaiveDateTime{} = datetime) do
    Calendar.strftime(datetime, "%b %d, %Y")
  end
end
