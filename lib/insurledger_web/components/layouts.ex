defmodule InsurLedgerWeb.Layouts do
  @moduledoc """
  This module holds layouts and related functionality
  used by your application.
  """
  use InsurLedgerWeb, :html

  # Embed all files in layouts/* within this module.
  # The default root.html.heex file contains the HTML
  # skeleton of your application, namely HTML headers
  # and other static content.
  embed_templates "layouts/*"

  @doc """
  Renders your app layout.

  This function is typically invoked from every template,
  and it often contains your application menu, sidebar,
  or similar.

  ## Examples

      <Layouts.app flash={@flash}>
        <h1>Content</h1>
      </Layouts.app>

  """
  attr :flash, :map, required: true, doc: "the map of flash messages"

  attr :current_scope, :map,
    default: nil,
    doc: "the current [scope](https://hexdocs.pm/phoenix/scopes.html)"

  attr :full_width, :boolean, default: false

  slot :inner_block, required: true

  def app(assigns) do
    ~H"""
    <header class="fixed top-0 left-0 right-0 z-50 transition-all duration-500 border-b border-base-content/5 bg-base-100/80 backdrop-blur-xl">
      <div class="max-w-7xl mx-auto px-6 h-20 flex items-center justify-between">
        <a href="/" class="flex items-center gap-2 group">
          <div class="w-10 h-10 bg-primary rounded-2xl flex items-center justify-center transition-transform group-hover:rotate-12 tap-scale">
            <span class="text-primary-content font-black text-xl">S</span>
          </div>
          <span class="text-xl font-bold text-base-content tracking-tight">insurledger</span>
        </a>

        <nav class="hidden md:flex items-center gap-8">
          <a href="#features" class="text-sm font-medium text-base-content/60 hover:text-base-content transition-colors">Features</a>
          <a href="#how-it-works" class="text-sm font-medium text-base-content/60 hover:text-base-content transition-colors">How it works</a>
          <a href="#support" class="text-sm font-medium text-base-content/60 hover:text-base-content transition-colors">Support</a>
        </nav>

        <div class="flex items-center gap-4">
          <div class="hidden sm:block">
            <.theme_toggle />
          </div>
          <a href="#" class="pill-button bg-primary text-primary-content tracking-tight hover:shadow-lg hover:shadow-primary/20">
            Get Started
            <.icon name="hero-arrow-right-mini" class="size-4" />
          </a>
        </div>
      </div>
    </header>

    <main class={["min-h-screen pt-20", !@full_width && "max-w-7xl mx-auto px-6 py-10"]}>
      {render_slot(@inner_block)}
    </main>

    <footer class="bg-base-200 py-24 border-t border-base-content/5 overflow-hidden relative">
      <div class="max-w-7xl mx-auto px-6 relative z-10">
        <div class="grid grid-cols-1 md:grid-cols-12 gap-16 mb-20">
          <div class="md:col-span-4 space-y-8">
            <div class="flex items-center gap-2">
              <div class="w-8 h-8 bg-primary rounded-xl flex items-center justify-center">
                <span class="text-primary-content font-black text-sm">S</span>
              </div>
              <span class="text-xl font-bold tracking-tight">insurledger</span>
            </div>
            <p class="text-base-content/50 leading-relaxed text-lg max-w-xs">
              Next-generation payment infrastructure for Ghana's digital economy. Instant, secure, and transparent.
            </p>
            <div class="flex gap-4">
              <a href="#" class="w-10 h-10 rounded-full border border-base-content/10 flex items-center justify-center hover:bg-primary hover:text-primary-content transition-all shadow-sm">
                <.icon name="hero-globe-alt" class="size-5" />
              </a>
              <a href="#" class="w-10 h-10 rounded-full border border-base-content/10 flex items-center justify-center hover:bg-primary hover:text-primary-content transition-all shadow-sm">
                <.icon name="hero-chat-bubble-left-right" class="size-5" />
              </a>
            </div>
          </div>

          <div class="md:col-span-2">
            <h4 class="font-bold text-sm mb-6 uppercase tracking-widest text-base-content/40">Product</h4>
            <ul class="space-y-4 text-base-content/60 font-medium">
              <li><a href="#" class="hover:text-primary transition-colors">Marketplace</a></li>
              <li><a href="#" class="hover:text-primary transition-colors">Merchant Suite</a></li>
              <li><a href="#" class="hover:text-primary transition-colors">Security</a></li>
            </ul>
          </div>

          <div class="md:col-span-2">
            <h4 class="font-bold text-sm mb-6 uppercase tracking-widest text-base-content/40">Resources</h4>
            <ul class="space-y-4 text-base-content/60 font-medium">
              <li><a href="#" class="hover:text-primary transition-colors">API Docs</a></li>
              <li><a href="#" class="hover:text-primary transition-colors">Guides</a></li>
              <li><a href="#" class="hover:text-primary transition-colors">Support</a></li>
            </ul>
          </div>

          <div class="md:col-span-4">
            <h4 class="font-bold text-sm mb-6 uppercase tracking-widest text-base-content/40">Stay Updated</h4>
            <p class="text-base-content/50 mb-6 font-medium">Get the latest on InsurLedger protocol and fintech updates.</p>
            <div class="flex gap-2">
              <input type="email" placeholder="email@insurledger.app" class="bg-base-100 border border-base-content/10 rounded-full px-6 py-3 flex-1 focus:outline-none focus:border-primary transition-all text-sm"/>
              <button class="bg-primary text-primary-content px-6 py-3 rounded-full font-bold text-sm tap-scale">Join</button>
            </div>
          </div>
        </div>

        <div class="pt-8 border-t border-base-content/5 flex flex-col md:flex-row justify-between items-center gap-6 text-[10px] uppercase tracking-[0.2em] font-bold text-base-content/30">
          <p>© {DateTime.utc_now().year} SHIKA TECH LABS. BUILT IN ACCRA.</p>
          <div class="flex gap-8">
            <a href="#" class="hover:text-primary transition-colors">Privacy</a>
            <a href="#" class="hover:text-primary transition-colors">Terms</a>
            <a href="#" class="hover:text-primary transition-colors">Status</a>
          </div>
        </div>
      </div>
    </footer>

    <.flash_group flash={@flash} />
    """
  end

  @doc """
  Shows the flash group with standard titles and content.

  ## Examples

      <.flash_group flash={@flash} />
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :id, :string, default: "flash-group", doc: "the optional id of flash container"

  def flash_group(assigns) do
    ~H"""
    <div id={@id} aria-live="polite">
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />

      <.flash
        id="client-error"
        kind={:error}
        title={gettext("We can't find the internet")}
        phx-disconnected={show(".phx-client-error #client-error") |> JS.remove_attribute("hidden")}
        phx-connected={hide("#client-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>

      <.flash
        id="server-error"
        kind={:error}
        title={gettext("Something went wrong!")}
        phx-disconnected={show(".phx-server-error #server-error") |> JS.remove_attribute("hidden")}
        phx-connected={hide("#server-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>
    </div>
    """
  end

  @doc """
  Provides dark vs light theme toggle based on themes defined in app.css.

  See <head> in root.html.heex which applies the theme before page load.
  """
  def theme_toggle(assigns) do
    ~H"""
    <div class="card relative flex flex-row items-center border-2 border-base-300 bg-base-300 rounded-full">
      <div class="absolute w-1/3 h-full rounded-full border-1 border-base-200 bg-base-100 brightness-200 left-0 [[data-theme=light]_&]:left-1/3 [[data-theme=dark]_&]:left-2/3 transition-[left]" />

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="system"
      >
        <.icon name="hero-computer-desktop-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="light"
      >
        <.icon name="hero-sun-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="dark"
      >
        <.icon name="hero-moon-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>
    </div>
    """
  end
end
