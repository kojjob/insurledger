defmodule InsurLedgerWeb.MerchantConsole.QRCodesLive do
  @moduledoc """
  LiveView for merchant QR code management.

  Displays all terminals grouped by location with QR code generation capabilities.
  Supports both static (customer enters amount) and dynamic (preset amount) QR codes.
  """

  use InsurLedgerWeb, :live_view

  alias InsurLedger.{Merchants, QR}
  alias InsurLedgerWeb.MerchantLayout

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "QR Codes")
     |> assign(:merchant, nil)
     |> assign(:locations, [])
     |> assign(:terminals, [])
     |> assign(:selected_terminal, nil)
     |> assign(:qr_modal_open, false)
     |> assign(:dynamic_qr_modal_open, false)
     |> assign(:current_qr, nil)
     |> assign(:loading, true)}
  end

  @impl true
  def handle_params(%{"merchant_id" => merchant_id}, _uri, socket) do
    if connected?(socket) do
      send(self(), {:load_data, merchant_id})
    end

    {:noreply,
     socket
     |> assign(:merchant_id, merchant_id)
     |> assign(:loading, true)}
  end

  @impl true
  def handle_info({:load_data, merchant_id}, socket) do
    case Merchants.get_merchant(merchant_id) do
      nil ->
        {:noreply,
         socket
         |> put_flash(:error, "Merchant not found")
         |> assign(:loading, false)}

      merchant ->
        locations = Merchants.list_merchant_locations(merchant)

        terminals =
          locations
          |> Enum.flat_map(fn location ->
            Merchants.list_location_terminals(location)
            |> Enum.map(fn terminal -> Map.put(terminal, :location, location) end)
          end)

        {:noreply,
         socket
         |> assign(:merchant, merchant)
         |> assign(:locations, locations)
         |> assign(:terminals, terminals)
         |> assign(:loading, false)}
    end
  end

  @impl true
  def handle_event("view-qr", %{"terminal-id" => terminal_id}, socket) do
    terminal = Enum.find(socket.assigns.terminals, &(&1.id == terminal_id))

    case QR.generate_static_qr(terminal.terminal_id) do
      {:ok, qr_data} ->
        {:ok, qr_image} = QR.generate_qr_image(qr_data.payload, format: :svg, size: 250)

        {:noreply,
         socket
         |> assign(:selected_terminal, terminal)
         |> assign(:current_qr, %{data: qr_data, image: qr_image, type: :static})
         |> assign(:qr_modal_open, true)}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Failed to generate QR code: #{reason}")}
    end
  end

  def handle_event("generate-dynamic", %{"terminal-id" => terminal_id}, socket) do
    terminal = Enum.find(socket.assigns.terminals, &(&1.id == terminal_id))

    {:noreply,
     socket
     |> assign(:selected_terminal, terminal)
     |> assign(:dynamic_qr_modal_open, true)}
  end

  def handle_event("submit-dynamic-qr", %{"amount" => amount_str}, socket) do
    terminal = socket.assigns.selected_terminal

    with {amount, _} <- parse_amount(amount_str),
         {:ok, qr_data} <- QR.generate_dynamic_qr(terminal.terminal_id, %{amount: amount}),
         {:ok, qr_image} <- QR.generate_qr_image(qr_data.payload, format: :svg, size: 250) do
      {:noreply,
       socket
       |> assign(:current_qr, %{data: qr_data, image: qr_image, type: :dynamic, amount: amount})
       |> assign(:dynamic_qr_modal_open, false)
       |> assign(:qr_modal_open, true)}
    else
      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Failed to generate QR: #{reason}")}

      :error ->
        {:noreply, put_flash(socket, :error, "Invalid amount")}
    end
  end

  def handle_event("close-modal", _, socket) do
    {:noreply,
     socket
     |> assign(:qr_modal_open, false)
     |> assign(:dynamic_qr_modal_open, false)
     |> assign(:selected_terminal, nil)
     |> assign(:current_qr, nil)}
  end

  def handle_event("download-qr", %{"format" => format}, socket) do
    case socket.assigns.current_qr do
      %{data: qr_data} ->
        format_atom = String.to_existing_atom(format)
        {:ok, image_data} = QR.generate_qr_image(qr_data.payload, format: format_atom, size: 400)

        # For SVG, we need to encode as base64 for download
        download_data =
          case format_atom do
            :svg -> Base.encode64(image_data)
            :png -> Base.encode64(image_data)
          end

        {:noreply,
         push_event(socket, "download-file", %{
           data: download_data,
           filename: "qr-#{socket.assigns.selected_terminal.terminal_id}.#{format}",
           mime_type: if(format_atom == :svg, do: "image/svg+xml", else: "image/png")
         })}

      _ ->
        {:noreply, put_flash(socket, :error, "No QR code to download")}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <MerchantLayout.console
      merchant={@merchant}
      active_page={:qr_codes}
      balance={0}
    >
      <:page_title>QR Codes</:page_title>
      <:subtitle>Manage payment QR codes for your terminals</:subtitle>

      <:actions>
        <.link
          navigate={~p"/merchant/settings/#{@merchant_id}"}
          class="btn btn-outline btn-sm gap-2"
        >
          <.icon name="hero-cog-6-tooth" class="w-4 h-4" />
          Manage Terminals
        </.link>
      </:actions>

      <:content>
        <div class="space-y-6">
          <%= if @loading do %>
            <div class="flex items-center justify-center py-12">
              <span class="loading loading-spinner loading-lg text-primary"></span>
            </div>
          <% else %>
            <%= if Enum.empty?(@terminals) do %>
              <.empty_state merchant_id={@merchant_id} />
            <% else %>
              <%= for location <- @locations do %>
                <.location_section
                  location={location}
                  terminals={Enum.filter(@terminals, &(&1.location.id == location.id))}
                />
              <% end %>
            <% end %>
          <% end %>
        </div>

        <!-- QR Code View Modal -->
        <%= if @qr_modal_open and @current_qr do %>
          <.qr_modal
            terminal={@selected_terminal}
            qr={@current_qr}
            on_close="close-modal"
          />
        <% end %>

        <!-- Dynamic QR Form Modal -->
        <%= if @dynamic_qr_modal_open and @selected_terminal do %>
          <.dynamic_qr_form_modal
            terminal={@selected_terminal}
            on_close="close-modal"
          />
        <% end %>
      </:content>
    </MerchantLayout.console>
    """
  end

  # ============================================================================
  # Component Functions
  # ============================================================================

  defp empty_state(assigns) do
    ~H"""
    <div class="glass-card p-12 text-center">
      <div class="w-16 h-16 mx-auto mb-4 rounded-full bg-base-200 flex items-center justify-center">
        <.icon name="hero-qr-code" class="w-8 h-8 text-base-content/50" />
      </div>
      <h3 class="text-lg font-semibold text-base-content mb-2">No terminals found</h3>
      <p class="text-base-content/70 mb-6">
        Create terminals to generate QR codes for accepting payments.
      </p>
      <.link
        navigate={~p"/merchant/settings/#{@merchant_id}"}
        class="btn btn-primary gap-2"
      >
        <.icon name="hero-plus" class="w-4 h-4" />
        Add Terminal
      </.link>
    </div>
    """
  end

  defp location_section(assigns) do
    ~H"""
    <div class="glass-card overflow-hidden">
      <div class="bg-base-200/50 px-6 py-4 border-b border-base-content/10">
        <div class="flex items-center gap-3">
          <div class="w-10 h-10 rounded-lg bg-primary/10 flex items-center justify-center">
            <.icon name="hero-map-pin" class="w-5 h-5 text-primary" />
          </div>
          <div>
            <h3 class="font-semibold text-base-content"><%= @location.name %></h3>
            <p class="text-sm text-base-content/60"><%= @location.address %>, <%= @location.city %></p>
          </div>
        </div>
      </div>

      <div class="divide-y divide-base-content/10">
        <%= for terminal <- @terminals do %>
          <.terminal_row terminal={terminal} />
        <% end %>
      </div>
    </div>
    """
  end

  defp terminal_row(assigns) do
    ~H"""
    <div
      class="px-6 py-4 flex items-center justify-between hover:bg-base-100/50 transition-colors"
      data-terminal-id={@terminal.id}
    >
      <div class="flex items-center gap-4">
        <div class={"w-10 h-10 rounded-lg flex items-center justify-center #{terminal_icon_bg(@terminal.terminal_type)}"}>
          <.icon name={terminal_icon(@terminal.terminal_type)} class="w-5 h-5" />
        </div>
        <div>
          <div class="flex items-center gap-2">
            <span class="font-medium text-base-content"><%= @terminal.name %></span>
            <span class={"badge badge-sm #{terminal_type_badge(@terminal.terminal_type)}"}>
              <%= format_terminal_type(@terminal.terminal_type) %>
            </span>
          </div>
          <p class="text-sm text-base-content/60 font-mono">
            ID: <%= String.slice(@terminal.terminal_id, 0..7) %>...
          </p>
        </div>
      </div>

      <div class="flex items-center gap-2">
        <button
          type="button"
          phx-click="view-qr"
          phx-value-terminal-id={@terminal.id}
          data-action="view-qr"
          class="btn btn-ghost btn-sm gap-2"
        >
          <.icon name="hero-qr-code" class="w-4 h-4" />
          View QR
        </button>
        <button
          type="button"
          phx-click="generate-dynamic"
          phx-value-terminal-id={@terminal.id}
          data-action="generate-dynamic"
          class="btn btn-primary btn-sm gap-2"
        >
          <.icon name="hero-currency-dollar" class="w-4 h-4" />
          Generate
        </button>
      </div>
    </div>
    """
  end

  defp qr_modal(assigns) do
    ~H"""
    <div class="modal modal-open">
      <div class="modal-backdrop" phx-click="close-modal"></div>
      <div class="modal-box max-w-md relative">
        <button
          type="button"
          phx-click="close-modal"
          class="btn btn-sm btn-circle btn-ghost absolute right-2 top-2"
        >
          ✕
        </button>

        <h3 class="text-lg font-bold mb-4">
          QR Code - <%= @terminal.name %>
        </h3>

        <div class="flex flex-col items-center">
          <div class="bg-white p-4 rounded-xl shadow-lg mb-4 qr-code">
            <%= raw(@qr.image) %>
          </div>

          <div class="text-center mb-4">
            <span class={"badge #{if @qr.type == :static, do: "badge-info", else: "badge-success"}"}>
              <%= if @qr.type == :static, do: "Static QR", else: "Dynamic QR" %>
            </span>
            <%= if @qr[:amount] do %>
              <p class="mt-2 text-lg font-semibold">
                GH₵ <%= format_amount(@qr.amount) %>
              </p>
            <% end %>
          </div>

          <div class="flex gap-2">
            <button
              type="button"
              phx-click="download-qr"
              phx-value-format="png"
              class="btn btn-outline btn-sm gap-2"
            >
              <.icon name="hero-arrow-down-tray" class="w-4 h-4" />
              Download PNG
            </button>
            <button
              type="button"
              phx-click="download-qr"
              phx-value-format="svg"
              class="btn btn-outline btn-sm gap-2"
            >
              <.icon name="hero-arrow-down-tray" class="w-4 h-4" />
              Download SVG
            </button>
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp dynamic_qr_form_modal(assigns) do
    ~H"""
    <div class="modal modal-open">
      <div class="modal-backdrop" phx-click="close-modal"></div>
      <div class="modal-box max-w-sm relative">
        <button
          type="button"
          phx-click="close-modal"
          class="btn btn-sm btn-circle btn-ghost absolute right-2 top-2"
        >
          ✕
        </button>

        <h3 class="text-lg font-bold mb-4">
          Generate Dynamic QR - <%= @terminal.name %>
        </h3>

        <p class="text-base-content/70 text-sm mb-4">
          Create a QR code with a preset amount. The customer will see this amount when they scan.
        </p>

        <form id="dynamic-qr-form" phx-submit="submit-dynamic-qr" class="space-y-4">
          <div class="form-control">
            <label class="label">
              <span class="label-text">Amount (GH₵)</span>
            </label>
            <input
              type="text"
              name="amount"
              placeholder="0.00"
              class="input input-bordered w-full"
              required
              pattern="^\d+(\.\d{1,2})?$"
              inputmode="decimal"
            />
          </div>

          <div class="modal-action">
            <button type="button" phx-click="close-modal" class="btn btn-ghost">
              Cancel
            </button>
            <button type="submit" class="btn btn-primary gap-2">
              <.icon name="hero-qr-code" class="w-4 h-4" />
              Generate QR
            </button>
          </div>
        </form>
      </div>
    </div>
    """
  end

  # ============================================================================
  # Helper Functions
  # ============================================================================

  defp parse_amount(amount_str) do
    # Parse amount string to pesewas (integer)
    case Float.parse(String.trim(amount_str)) do
      {amount, _} when amount > 0 ->
        {trunc(amount * 100), ""}

      _ ->
        :error
    end
  end

  defp format_amount(pesewas) when is_integer(pesewas) do
    cedis = pesewas / 100
    :erlang.float_to_binary(cedis, decimals: 2)
  end

  defp format_terminal_type(:static_qr), do: "Static"
  defp format_terminal_type(:dynamic_qr), do: "Dynamic"
  defp format_terminal_type(type), do: type |> to_string() |> String.capitalize()

  defp terminal_type_badge(:static_qr), do: "badge-info"
  defp terminal_type_badge(:dynamic_qr), do: "badge-success"
  defp terminal_type_badge(_), do: "badge-ghost"

  defp terminal_icon(:static_qr), do: "hero-qr-code"
  defp terminal_icon(:dynamic_qr), do: "hero-currency-dollar"
  defp terminal_icon(_), do: "hero-device-tablet"

  defp terminal_icon_bg(:static_qr), do: "bg-info/10 text-info"
  defp terminal_icon_bg(:dynamic_qr), do: "bg-success/10 text-success"
  defp terminal_icon_bg(_), do: "bg-base-200 text-base-content/50"
end
