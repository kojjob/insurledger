defmodule InsurLedgerWeb.MerchantConsole.ExportsLive do
  @moduledoc """
  LiveView for merchant data exports.

  Allows merchants to export their transactions and settlements
  to CSV format with date range filtering.
  """

  use InsurLedgerWeb, :live_view

  alias InsurLedger.{Merchants, Exports}
  alias InsurLedgerWeb.MerchantLayout

  @impl true
  def mount(_params, _session, socket) do
    today = Date.utc_today()
    default_from = Date.add(today, -30)

    {:ok,
     socket
     |> assign(:page_title, "Export Data")
     |> assign(:merchant, nil)
     |> assign(:loading, true)
     |> assign(:export_type, :transactions)
     |> assign(:from_date, default_from)
     |> assign(:to_date, today)
     |> assign(:status_filter, nil)
     |> assign(:transaction_count, 0)
     |> assign(:settlement_count, 0)
     |> assign(:exporting, false)}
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
        socket = update_counts(socket, merchant_id)

        {:noreply,
         socket
         |> assign(:merchant, merchant)
         |> assign(:loading, false)}
    end
  end

  @impl true
  def handle_event("select-export-type", %{"type" => type}, socket) do
    export_type = String.to_existing_atom(type)
    {:noreply, assign(socket, :export_type, export_type)}
  end

  def handle_event("update-filters", params, socket) do
    from_date = parse_date(params["from_date"])
    to_date = parse_date(params["to_date"])
    status_filter = parse_status(params["status"])

    socket =
      socket
      |> assign(:from_date, from_date)
      |> assign(:to_date, to_date)
      |> assign(:status_filter, status_filter)
      |> update_counts(socket.assigns.merchant_id)

    {:noreply, socket}
  end

  def handle_event("export", _params, socket) do
    socket = assign(socket, :exporting, true)

    opts = [
      from: socket.assigns.from_date,
      to: socket.assigns.to_date,
      status: socket.assigns.status_filter
    ]

    {:ok, csv_data} =
      case socket.assigns.export_type do
        :transactions ->
          Exports.export_transactions(socket.assigns.merchant_id, opts)

        :settlements ->
          Exports.export_settlements(socket.assigns.merchant_id, opts)
      end

    filename = generate_filename(socket.assigns.export_type, socket.assigns.from_date, socket.assigns.to_date)

    {:noreply,
     socket
     |> assign(:exporting, false)
     |> push_event("download-csv", %{
       data: Base.encode64(csv_data),
       filename: filename,
       mime_type: "text/csv"
     })}
  end

  def handle_event("close-modal", _, socket) do
    {:noreply, socket}
  end

  # ============================================================================
  # Private Helpers
  # ============================================================================

  defp update_counts(socket, merchant_id) do
    opts = [
      from: socket.assigns.from_date,
      to: socket.assigns.to_date,
      status: socket.assigns.status_filter
    ]

    transaction_count = Exports.count_exportable_transactions(merchant_id, opts)
    settlement_count = Exports.count_exportable_settlements(merchant_id, opts)

    socket
    |> assign(:transaction_count, transaction_count)
    |> assign(:settlement_count, settlement_count)
  end

  defp parse_date(""), do: nil
  defp parse_date(nil), do: nil

  defp parse_date(date_string) do
    case Date.from_iso8601(date_string) do
      {:ok, date} -> date
      _ -> nil
    end
  end

  defp parse_status(""), do: nil
  defp parse_status(nil), do: nil
  defp parse_status("all"), do: nil
  defp parse_status(status), do: String.to_existing_atom(status)

  defp generate_filename(export_type, from_date, to_date) do
    type_str = to_string(export_type)
    from_str = if from_date, do: Date.to_iso8601(from_date), else: "all"
    to_str = if to_date, do: Date.to_iso8601(to_date), else: "now"

    "insurledger-#{type_str}-#{from_str}-to-#{to_str}.csv"
  end

  # ============================================================================
  # Render
  # ============================================================================

  @impl true
  def render(assigns) do
    ~H"""
    <MerchantLayout.console
      merchant={@merchant}
      active_page={:exports}
      balance={0}
    >
      <:page_title>Export Data</:page_title>
      <:subtitle>Download your transaction and settlement data</:subtitle>

      <:content>
        <div class="space-y-6" id="exports-container" phx-hook="FileDownload">
          <%= if @loading do %>
            <div class="flex items-center justify-center py-12">
              <span class="loading loading-spinner loading-lg text-primary"></span>
            </div>
          <% else %>
            <!-- Export Type Selection -->
            <div class="glass-card p-6">
              <h3 class="text-lg font-semibold text-base-content mb-4">Select Export Type</h3>

              <div class="grid grid-cols-1 md:grid-cols-2 gap-4">
                <.export_type_card
                  type={:transactions}
                  selected={@export_type == :transactions}
                  count={@transaction_count}
                  title="Transactions"
                  description="Export all payment transactions"
                  icon="hero-banknotes"
                />

                <.export_type_card
                  type={:settlements}
                  selected={@export_type == :settlements}
                  count={@settlement_count}
                  title="Settlements"
                  description="Export settlement history"
                  icon="hero-building-library"
                />
              </div>
            </div>

            <!-- Date Range Filters -->
            <div class="glass-card p-6">
              <h3 class="text-lg font-semibold text-base-content mb-4">Filter Options</h3>

              <form phx-change="update-filters" class="grid grid-cols-1 md:grid-cols-3 gap-4">
                <div class="form-control">
                  <label class="label">
                    <span class="label-text">From Date</span>
                  </label>
                  <input
                    type="date"
                    name="from_date"
                    value={@from_date && Date.to_iso8601(@from_date)}
                    class="input input-bordered w-full"
                  />
                </div>

                <div class="form-control">
                  <label class="label">
                    <span class="label-text">To Date</span>
                  </label>
                  <input
                    type="date"
                    name="to_date"
                    value={@to_date && Date.to_iso8601(@to_date)}
                    class="input input-bordered w-full"
                  />
                </div>

                <div class="form-control">
                  <label class="label">
                    <span class="label-text">Status</span>
                  </label>
                  <select name="status" class="select select-bordered w-full">
                    <option value="all" selected={@status_filter == nil}>All Statuses</option>
                    <%= if @export_type == :transactions do %>
                      <option value="pending" selected={@status_filter == :pending}>Pending</option>
                      <option value="completed" selected={@status_filter == :completed}>Completed</option>
                      <option value="failed" selected={@status_filter == :failed}>Failed</option>
                    <% else %>
                      <option value="pending" selected={@status_filter == :pending}>Pending</option>
                      <option value="processing" selected={@status_filter == :processing}>Processing</option>
                      <option value="completed" selected={@status_filter == :completed}>Completed</option>
                      <option value="failed" selected={@status_filter == :failed}>Failed</option>
                    <% end %>
                  </select>
                </div>
              </form>
            </div>

            <!-- Export Preview & Action -->
            <div class="glass-card p-6">
              <div class="flex items-center justify-between mb-4">
                <div>
                  <h3 class="text-lg font-semibold text-base-content">Export Preview</h3>
                  <p class="text-base-content/70 text-sm mt-1">
                    <%= export_summary(@export_type, @transaction_count, @settlement_count) %>
                  </p>
                </div>

                <button
                  type="button"
                  phx-click="export"
                  disabled={@exporting || export_count(@export_type, @transaction_count, @settlement_count) == 0}
                  class="btn btn-primary gap-2"
                >
                  <%= if @exporting do %>
                    <span class="loading loading-spinner loading-sm"></span>
                    Exporting...
                  <% else %>
                    <.icon name="hero-arrow-down-tray" class="w-5 h-5" />
                    Download CSV
                  <% end %>
                </button>
              </div>

              <!-- Columns Preview -->
              <div class="mt-4">
                <h4 class="text-sm font-medium text-base-content/70 mb-2">Columns Included:</h4>
                <div class="flex flex-wrap gap-2">
                  <%= for column <- columns_for_type(@export_type) do %>
                    <span class="badge badge-outline"><%= column %></span>
                  <% end %>
                </div>
              </div>
            </div>

            <!-- Quick Export Buttons -->
            <div class="glass-card p-6">
              <h3 class="text-lg font-semibold text-base-content mb-4">Quick Exports</h3>

              <div class="grid grid-cols-2 md:grid-cols-4 gap-4">
                <.quick_export_button
                  label="Last 7 Days"
                  days={7}
                  current_from={@from_date}
                  current_to={@to_date}
                />
                <.quick_export_button
                  label="Last 30 Days"
                  days={30}
                  current_from={@from_date}
                  current_to={@to_date}
                />
                <.quick_export_button
                  label="Last 90 Days"
                  days={90}
                  current_from={@from_date}
                  current_to={@to_date}
                />
                <.quick_export_button
                  label="This Year"
                  days={:year}
                  current_from={@from_date}
                  current_to={@to_date}
                />
              </div>
            </div>
          <% end %>
        </div>
      </:content>
    </MerchantLayout.console>
    """
  end

  # ============================================================================
  # Component Functions
  # ============================================================================

  defp export_type_card(assigns) do
    ~H"""
    <button
      type="button"
      phx-click="select-export-type"
      phx-value-type={@type}
      class={"p-4 rounded-xl border-2 transition-all cursor-pointer text-left #{if @selected, do: "border-primary bg-primary/10", else: "border-base-content/10 hover:border-primary/50"}"}
    >
      <div class="flex items-start gap-4">
        <div class={"w-12 h-12 rounded-lg flex items-center justify-center #{if @selected, do: "bg-primary text-primary-content", else: "bg-base-200 text-base-content/70"}"}>
          <.icon name={@icon} class="w-6 h-6" />
        </div>

        <div class="flex-1">
          <div class="flex items-center justify-between">
            <h4 class="font-semibold text-base-content"><%= @title %></h4>
            <span class="badge badge-ghost"><%= @count %> records</span>
          </div>
          <p class="text-sm text-base-content/60 mt-1"><%= @description %></p>
        </div>
      </div>
    </button>
    """
  end

  defp quick_export_button(assigns) do
    today = Date.utc_today()

    {from_date, to_date} =
      case assigns.days do
        :year ->
          {Date.new!(today.year, 1, 1), today}

        days when is_integer(days) ->
          {Date.add(today, -days), today}
      end

    is_active =
      assigns.current_from == from_date && assigns.current_to == to_date

    assigns =
      assigns
      |> assign(:from_date, from_date)
      |> assign(:to_date, to_date)
      |> assign(:is_active, is_active)

    ~H"""
    <button
      type="button"
      phx-click="update-filters"
      phx-value-from_date={Date.to_iso8601(@from_date)}
      phx-value-to_date={Date.to_iso8601(@to_date)}
      phx-value-status=""
      class={"btn btn-sm #{if @is_active, do: "btn-primary", else: "btn-outline"}"}
    >
      <%= @label %>
    </button>
    """
  end

  defp export_summary(:transactions, count, _), do: "#{count} transactions ready to export"
  defp export_summary(:settlements, _, count), do: "#{count} settlements ready to export"

  defp export_count(:transactions, count, _), do: count
  defp export_count(:settlements, _, count), do: count

  defp columns_for_type(:transactions) do
    ["Reference", "Customer Phone", "Amount", "Currency", "Status", "Terminal", "Completed At", "Created At"]
  end

  defp columns_for_type(:settlements) do
    ["Settlement ID", "Gross Amount", "Fees", "Net Amount", "Payment Count", "Status", "Bank Account", "Period Start", "Period End", "Completed At"]
  end
end
