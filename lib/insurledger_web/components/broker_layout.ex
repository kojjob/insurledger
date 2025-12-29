defmodule InsurLedgerWeb.BrokerLayout do
  @moduledoc """
  Shared layout component for the Broker Console.
  Provides consistent sidebar navigation and top navbar across all broker pages.

  Used by insurance brokers to manage agents, view commissions, and oversee policies.
  """
  use InsurLedgerWeb, :html

  @doc """
  Renders the broker console layout with sidebar and navbar.

  ## Examples

      <BrokerLayout.console
        broker={@broker}
        broker_id={@broker_id}
        active_page={:dashboard}
      >
        <:page_title>Dashboard</:page_title>
        <:subtitle>Overview of your brokerage</:subtitle>
        <:content>
          <!-- Page content here -->
        </:content>
      </BrokerLayout.console>
  """
  attr :broker, :map, default: nil
  attr :broker_id, :string, default: nil
  attr :active_page, :atom, default: :dashboard

  slot :page_title
  slot :subtitle
  slot :actions
  slot :content, required: true

  def console(assigns) do
    ~H"""
    <div class="min-h-screen bg-base-200 dark:bg-base-100 flex transition-colors duration-300">
      <%!-- Sidebar --%>
      <.sidebar broker={@broker} broker_id={@broker_id} active_page={@active_page} />

      <%!-- Main Content --%>
      <div class="flex-1 lg:ml-72">
        <%!-- Top Navbar --%>
        <.navbar broker={@broker} broker_id={@broker_id} />

        <%!-- Page Content - Full width with responsive padding --%>
        <div class="px-4 sm:px-6 lg:px-8 xl:px-12 py-6 lg:py-8">
          <%!-- Page Header --%>
          <div class="flex flex-col lg:flex-row lg:items-center justify-between gap-4 mb-6 lg:mb-8">
            <div>
              <h1 class="text-2xl lg:text-3xl font-bold text-base-content">
                {render_slot(@page_title)}
              </h1>
              <p :if={@subtitle != []} class="text-base-content/60 mt-1 text-sm lg:text-base">
                {render_slot(@subtitle)}
              </p>
            </div>
            <div :if={@actions != []} class="flex items-center gap-3">
              {render_slot(@actions)}
            </div>
          </div>

          <%!-- Main Content Slot --%>
          {render_slot(@content)}
        </div>
      </div>

      <%!-- Mobile Sidebar Overlay (hidden by default) --%>
      <.mobile_sidebar broker={@broker} broker_id={@broker_id} active_page={@active_page} />
    </div>
    """
  end

  # Sidebar component
  attr :broker, :map, default: nil
  attr :broker_id, :string, default: nil
  attr :active_page, :atom, default: :dashboard

  defp sidebar(assigns) do
    ~H"""
    <aside class="hidden lg:flex lg:flex-col w-72 bg-base-100 border-r border-base-content/10 min-h-screen fixed left-0 top-0 z-40 transition-colors duration-300">
      <%!-- Logo --%>
      <div class="p-6 border-b border-base-content/10">
        <div class="flex items-center gap-3">
          <div class="w-11 h-11 rounded-xl bg-gradient-to-br from-secondary to-secondary/80 flex items-center justify-center shadow-lg shadow-secondary/20">
            <svg class="w-6 h-6 text-secondary-content" fill="currentColor" viewBox="0 0 24 24">
              <path d="M12 2C6.48 2 2 6.48 2 12s4.48 10 10 10 10-4.48 10-10S17.52 2 12 2zm-2 15l-5-5 1.41-1.41L10 14.17l7.59-7.59L19 8l-9 9z"/>
            </svg>
          </div>
          <div>
            <h1 class="font-bold text-base-content text-lg">InsurLedger</h1>
            <p class="text-xs text-base-content/50">Broker Console</p>
          </div>
        </div>
      </div>

      <%!-- Navigation --%>
      <nav class="flex-1 p-4 space-y-1 overflow-y-auto">
        <p class="text-xs font-semibold text-base-content/40 uppercase tracking-wider px-3 mb-3">Overview</p>

        <.nav_link
          href={if @broker_id, do: ~p"/broker/dashboard/#{@broker_id}", else: ~p"/broker/dashboard"}
          active={@active_page == :dashboard}
          icon="dashboard"
        >
          Dashboard
        </.nav_link>

        <p class="text-xs font-semibold text-base-content/40 uppercase tracking-wider px-3 mt-6 mb-3">Team Management</p>

        <.nav_link
          href={if @broker_id, do: ~p"/broker/agents/#{@broker_id}", else: "#"}
          active={@active_page == :agents}
          disabled={@broker_id == nil}
          icon="agents"
        >
          Agents
        </.nav_link>

        <p class="text-xs font-semibold text-base-content/40 uppercase tracking-wider px-3 mt-6 mb-3">Business</p>

        <.nav_link
          href={if @broker_id, do: ~p"/broker/policies/#{@broker_id}", else: "#"}
          active={@active_page == :policies}
          disabled={@broker_id == nil}
          icon="policies"
        >
          Policies
        </.nav_link>

        <.nav_link
          href={if @broker_id, do: ~p"/broker/commissions/#{@broker_id}", else: "#"}
          active={@active_page == :commissions}
          disabled={@broker_id == nil}
          icon="commissions"
        >
          Commissions
        </.nav_link>

        <p class="text-xs font-semibold text-base-content/40 uppercase tracking-wider px-3 mt-6 mb-3">Settings</p>

        <.nav_link
          href={if @broker_id, do: ~p"/broker/settings/#{@broker_id}", else: "#"}
          active={@active_page == :settings}
          disabled={@broker_id == nil}
          icon="settings"
        >
          Settings
        </.nav_link>
      </nav>

      <%!-- Broker Info at Bottom --%>
      <div class="p-4 border-t border-base-content/10">
        <div class="flex items-center gap-3 px-3 py-2 rounded-xl hover:bg-base-200 transition-colors cursor-pointer">
          <div class="w-10 h-10 rounded-xl bg-gradient-to-br from-secondary/20 to-secondary/30 flex items-center justify-center text-secondary font-bold text-sm">
            {String.slice(@broker && @broker.business_name || "B", 0, 2) |> String.upcase()}
          </div>
          <div class="flex-1 min-w-0">
            <p class="font-medium text-base-content truncate text-sm">{@broker && @broker.business_name || "Broker"}</p>
            <p class="text-xs text-base-content/50 truncate">{String.slice(@broker_id || "--------", 0..7)}</p>
          </div>
          <svg class="w-4 h-4 text-base-content/40" fill="none" stroke="currentColor" viewBox="0 0 24 24">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M8 9l4-4 4 4m0 6l-4 4-4-4" />
          </svg>
        </div>
      </div>
    </aside>
    """
  end

  # Navigation link component
  attr :href, :string, required: true
  attr :active, :boolean, default: false
  attr :disabled, :boolean, default: false
  attr :icon, :string, required: true
  slot :inner_block, required: true

  defp nav_link(assigns) do
    ~H"""
    <%= if @disabled do %>
      <span
        class="flex items-center gap-3 px-3 py-2.5 rounded-xl font-medium text-base-content/30 cursor-not-allowed"
        title="Select a broker first"
      >
        <.nav_icon name={@icon} />
        {render_slot(@inner_block)}
      </span>
    <% else %>
      <a
        href={@href}
        class={[
          "flex items-center gap-3 px-3 py-2.5 rounded-xl font-medium transition-all duration-200",
          @active && "bg-secondary/10 text-secondary shadow-sm",
          !@active && "text-base-content/70 hover:bg-base-200 hover:text-base-content"
        ]}
      >
        <.nav_icon name={@icon} />
        {render_slot(@inner_block)}
      </a>
    <% end %>
    """
  end

  # Navigation icons
  defp nav_icon(%{name: "dashboard"} = assigns) do
    ~H"""
    <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
      <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M3 12l2-2m0 0l7-7 7 7M5 10v10a1 1 0 001 1h3m10-11l2 2m-2-2v10a1 1 0 01-1 1h-3m-6 0a1 1 0 001-1v-4a1 1 0 011-1h2a1 1 0 011 1v4a1 1 0 001 1m-6 0h6" />
    </svg>
    """
  end

  defp nav_icon(%{name: "agents"} = assigns) do
    ~H"""
    <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
      <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M17 20h5v-2a3 3 0 00-5.356-1.857M17 20H7m10 0v-2c0-.656-.126-1.283-.356-1.857M7 20H2v-2a3 3 0 015.356-1.857M7 20v-2c0-.656.126-1.283.356-1.857m0 0a5.002 5.002 0 019.288 0M15 7a3 3 0 11-6 0 3 3 0 016 0zm6 3a2 2 0 11-4 0 2 2 0 014 0zM7 10a2 2 0 11-4 0 2 2 0 014 0z" />
    </svg>
    """
  end

  defp nav_icon(%{name: "policies"} = assigns) do
    ~H"""
    <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
      <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M9 12h6m-6 4h6m2 5H7a2 2 0 01-2-2V5a2 2 0 012-2h5.586a1 1 0 01.707.293l5.414 5.414a1 1 0 01.293.707V19a2 2 0 01-2 2z" />
    </svg>
    """
  end

  defp nav_icon(%{name: "commissions"} = assigns) do
    ~H"""
    <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
      <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M12 8c-1.657 0-3 .895-3 2s1.343 2 3 2 3 .895 3 2-1.343 2-3 2m0-8c1.11 0 2.08.402 2.599 1M12 8V7m0 1v8m0 0v1m0-1c-1.11 0-2.08-.402-2.599-1M21 12a9 9 0 11-18 0 9 9 0 0118 0z" />
    </svg>
    """
  end

  defp nav_icon(%{name: "settings"} = assigns) do
    ~H"""
    <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
      <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M10.325 4.317c.426-1.756 2.924-1.756 3.35 0a1.724 1.724 0 002.573 1.066c1.543-.94 3.31.826 2.37 2.37a1.724 1.724 0 001.065 2.572c1.756.426 1.756 2.924 0 3.35a1.724 1.724 0 00-1.066 2.573c.94 1.543-.826 3.31-2.37 2.37a1.724 1.724 0 00-2.572 1.065c-.426 1.756-2.924 1.756-3.35 0a1.724 1.724 0 00-2.573-1.066c-1.543.94-3.31-.826-2.37-2.37a1.724 1.724 0 00-1.065-2.572c-1.756-.426-1.756-2.924 0-3.35a1.724 1.724 0 001.066-2.573c-.94-1.543.826-3.31 2.37-2.37.996.608 2.296.07 2.572-1.065z" />
      <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M15 12a3 3 0 11-6 0 3 3 0 016 0z" />
    </svg>
    """
  end

  # Top Navbar component
  attr :broker, :map, default: nil
  attr :broker_id, :string, default: nil

  defp navbar(assigns) do
    ~H"""
    <header class="sticky top-0 z-30 bg-base-100/80 backdrop-blur-lg border-b border-base-content/10 transition-colors duration-300">
      <div class="px-4 sm:px-6 lg:px-8 xl:px-12">
        <div class="flex items-center justify-between h-16">
          <%!-- Mobile menu button --%>
          <button
            type="button"
            class="lg:hidden p-2 rounded-lg text-base-content/60 hover:bg-base-200 transition-colors"
            phx-click={toggle_mobile_menu()}
          >
            <svg class="w-6 h-6" fill="none" stroke="currentColor" viewBox="0 0 24 24">
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M4 6h16M4 12h16M4 18h16" />
            </svg>
          </button>

          <%!-- Search Bar --%>
          <div class="hidden sm:flex flex-1 max-w-lg">
            <div class="relative w-full">
              <div class="absolute inset-y-0 left-0 pl-3 flex items-center pointer-events-none">
                <svg class="w-5 h-5 text-base-content/40" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                  <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M21 21l-6-6m2-5a7 7 0 11-14 0 7 7 0 0114 0z" />
                </svg>
              </div>
              <input
                type="text"
                placeholder="Search agents, policies, commissions..."
                class="block w-full pl-10 pr-3 py-2.5 border border-base-content/10 rounded-xl bg-base-200/50 text-sm text-base-content placeholder-base-content/40 focus:outline-none focus:ring-2 focus:ring-secondary/20 focus:border-secondary transition-colors"
              />
              <div class="absolute inset-y-0 right-0 pr-3 flex items-center pointer-events-none">
                <span class="text-xs text-base-content/40 bg-base-content/10 px-1.5 py-0.5 rounded">⌘K</span>
              </div>
            </div>
          </div>

          <%!-- Right Actions --%>
          <div class="flex items-center gap-2 sm:gap-3">
            <%!-- Theme Toggle --%>
            <.theme_toggle />

            <%!-- Notifications --%>
            <button class="relative p-2 rounded-xl text-base-content/60 hover:bg-base-200 transition-colors">
              <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M15 17h5l-1.405-1.405A2.032 2.032 0 0118 14.158V11a6.002 6.002 0 00-4-5.659V5a2 2 0 10-4 0v.341C7.67 6.165 6 8.388 6 11v3.159c0 .538-.214 1.055-.595 1.436L4 17h5m6 0v1a3 3 0 11-6 0v-1m6 0H9" />
              </svg>
              <%!-- Notification badge --%>
              <span class="absolute top-1.5 right-1.5 w-2 h-2 bg-secondary rounded-full animate-pulse"></span>
            </button>

            <%!-- Settings Quick Access --%>
            <%= if @broker_id do %>
              <a
                href={~p"/broker/settings/#{@broker_id}"}
                class="p-2 rounded-xl text-base-content/60 hover:bg-base-200 transition-colors"
              >
                <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                  <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M10.325 4.317c.426-1.756 2.924-1.756 3.35 0a1.724 1.724 0 002.573 1.066c1.543-.94 3.31.826 2.37 2.37a1.724 1.724 0 001.065 2.572c1.756.426 1.756 2.924 0 3.35a1.724 1.724 0 00-1.066 2.573c.94 1.543-.826 3.31-2.37 2.37a1.724 1.724 0 00-2.572 1.065c-.426 1.756-2.924 1.756-3.35 0a1.724 1.724 0 00-2.573-1.066c-1.543.94-3.31-.826-2.37-2.37a1.724 1.724 0 00-1.065-2.572c-1.756-.426-1.756-2.924 0-3.35a1.724 1.724 0 001.066-2.573c-.94-1.543.826-3.31 2.37-2.37.996.608 2.296.07 2.572-1.065z" />
                  <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M15 12a3 3 0 11-6 0 3 3 0 016 0z" />
                </svg>
              </a>
            <% end %>

            <%!-- Profile Avatar --%>
            <button class="flex items-center gap-3 p-1.5 rounded-xl hover:bg-base-200 transition-colors">
              <div class="w-8 h-8 rounded-full bg-gradient-to-br from-secondary to-secondary/80 flex items-center justify-center text-secondary-content font-bold text-sm shadow-lg shadow-secondary/20">
                {String.slice(@broker && @broker.business_name || "B", 0, 1) |> String.upcase()}
              </div>
              <svg class="w-4 h-4 text-base-content/40 hidden sm:block" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M19 9l-7 7-7-7" />
              </svg>
            </button>
          </div>
        </div>
      </div>
    </header>
    """
  end

  # Theme toggle component for dark/light mode
  defp theme_toggle(assigns) do
    ~H"""
    <div class="flex items-center gap-1 p-1 bg-base-200/50 rounded-xl">
      <button
        class="p-1.5 rounded-lg hover:bg-base-300 transition-colors [[data-theme=light]_&]:bg-base-100 [[data-theme=light]_&]:shadow-sm"
        phx-click={Phoenix.LiveView.JS.dispatch("phx:set-theme")}
        data-phx-theme="light"
        title="Light mode"
      >
        <svg class="w-4 h-4 text-base-content/70" fill="none" stroke="currentColor" viewBox="0 0 24 24">
          <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M12 3v1m0 16v1m9-9h-1M4 12H3m15.364 6.364l-.707-.707M6.343 6.343l-.707-.707m12.728 0l-.707.707M6.343 17.657l-.707.707M16 12a4 4 0 11-8 0 4 4 0 018 0z" />
        </svg>
      </button>
      <button
        class="p-1.5 rounded-lg hover:bg-base-300 transition-colors [[data-theme=dark]_&]:bg-base-100 [[data-theme=dark]_&]:shadow-sm"
        phx-click={Phoenix.LiveView.JS.dispatch("phx:set-theme")}
        data-phx-theme="dark"
        title="Dark mode"
      >
        <svg class="w-4 h-4 text-base-content/70" fill="none" stroke="currentColor" viewBox="0 0 24 24">
          <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M20.354 15.354A9 9 0 018.646 3.646 9.003 9.003 0 0012 21a9.003 9.003 0 008.354-5.646z" />
        </svg>
      </button>
    </div>
    """
  end

  # Mobile Sidebar (hidden by default, shown via JS)
  attr :broker, :map, default: nil
  attr :broker_id, :string, default: nil
  attr :active_page, :atom, default: :dashboard

  defp mobile_sidebar(assigns) do
    ~H"""
    <div
      id="mobile-sidebar"
      class="fixed inset-0 z-50 lg:hidden hidden"
      aria-modal="true"
    >
      <%!-- Backdrop --%>
      <div
        class="fixed inset-0 bg-base-content/50 backdrop-blur-sm"
        phx-click={toggle_mobile_menu()}
      >
      </div>

      <%!-- Sidebar Panel --%>
      <div class="fixed inset-y-0 left-0 w-72 bg-base-100 shadow-xl transition-colors duration-300">
        <%!-- Close button --%>
        <div class="absolute top-4 right-4">
          <button
            type="button"
            class="p-2 rounded-lg text-base-content/60 hover:bg-base-200 transition-colors"
            phx-click={toggle_mobile_menu()}
          >
            <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M6 18L18 6M6 6l12 12" />
            </svg>
          </button>
        </div>

        <%!-- Logo --%>
        <div class="p-6 border-b border-base-content/10">
          <div class="flex items-center gap-3">
            <div class="w-11 h-11 rounded-xl bg-gradient-to-br from-secondary to-secondary/80 flex items-center justify-center shadow-lg shadow-secondary/20">
              <svg class="w-6 h-6 text-secondary-content" fill="currentColor" viewBox="0 0 24 24">
                <path d="M12 2C6.48 2 2 6.48 2 12s4.48 10 10 10 10-4.48 10-10S17.52 2 12 2zm-2 15l-5-5 1.41-1.41L10 14.17l7.59-7.59L19 8l-9 9z"/>
              </svg>
            </div>
            <div>
              <h1 class="font-bold text-base-content text-lg">InsurLedger</h1>
              <p class="text-xs text-base-content/50">Broker Console</p>
            </div>
          </div>
        </div>

        <%!-- Navigation --%>
        <nav class="p-4 space-y-1 overflow-y-auto" style="max-height: calc(100vh - 180px);">
          <p class="text-xs font-semibold text-base-content/40 uppercase tracking-wider px-3 mb-3">Overview</p>

          <.nav_link
            href={if @broker_id, do: ~p"/broker/dashboard/#{@broker_id}", else: ~p"/broker/dashboard"}
            active={@active_page == :dashboard}
            icon="dashboard"
          >
            Dashboard
          </.nav_link>

          <p class="text-xs font-semibold text-base-content/40 uppercase tracking-wider px-3 mt-6 mb-3">Team Management</p>

          <.nav_link
            href={if @broker_id, do: ~p"/broker/agents/#{@broker_id}", else: "#"}
            active={@active_page == :agents}
            disabled={@broker_id == nil}
            icon="agents"
          >
            Agents
          </.nav_link>

          <p class="text-xs font-semibold text-base-content/40 uppercase tracking-wider px-3 mt-6 mb-3">Business</p>

          <.nav_link
            href={if @broker_id, do: ~p"/broker/policies/#{@broker_id}", else: "#"}
            active={@active_page == :policies}
            disabled={@broker_id == nil}
            icon="policies"
          >
            Policies
          </.nav_link>

          <.nav_link
            href={if @broker_id, do: ~p"/broker/commissions/#{@broker_id}", else: "#"}
            active={@active_page == :commissions}
            disabled={@broker_id == nil}
            icon="commissions"
          >
            Commissions
          </.nav_link>

          <p class="text-xs font-semibold text-base-content/40 uppercase tracking-wider px-3 mt-6 mb-3">Settings</p>

          <.nav_link
            href={if @broker_id, do: ~p"/broker/settings/#{@broker_id}", else: "#"}
            active={@active_page == :settings}
            disabled={@broker_id == nil}
            icon="settings"
          >
            Settings
          </.nav_link>
        </nav>

        <%!-- Broker Info at Bottom --%>
        <div class="absolute bottom-0 left-0 right-0 p-4 border-t border-base-content/10 bg-base-100">
          <div class="flex items-center gap-3 px-3 py-2 rounded-xl hover:bg-base-200 transition-colors cursor-pointer">
            <div class="w-10 h-10 rounded-xl bg-gradient-to-br from-secondary/20 to-secondary/30 flex items-center justify-center text-secondary font-bold text-sm">
              {String.slice(@broker && @broker.business_name || "B", 0, 2) |> String.upcase()}
            </div>
            <div class="flex-1 min-w-0">
              <p class="font-medium text-base-content truncate text-sm">{@broker && @broker.business_name || "Broker"}</p>
              <p class="text-xs text-base-content/50 truncate">{String.slice(@broker_id || "--------", 0..7)}</p>
            </div>
            <svg class="w-4 h-4 text-base-content/40" fill="none" stroke="currentColor" viewBox="0 0 24 24">
              <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M8 9l4-4 4 4m0 6l-4 4-4-4" />
            </svg>
          </div>
        </div>
      </div>
    </div>
    """
  end

  # JS command to toggle mobile menu
  defp toggle_mobile_menu do
    Phoenix.LiveView.JS.toggle(
      to: "#mobile-sidebar",
      in: {"transition-opacity duration-300", "opacity-0", "opacity-100"},
      out: {"transition-opacity duration-300", "opacity-100", "opacity-0"}
    )
  end
end
