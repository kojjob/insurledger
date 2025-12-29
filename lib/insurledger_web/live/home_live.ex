defmodule InsurLedgerWeb.HomeLive do
  use InsurLedgerWeb, :live_view

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "InsurLedger - Payments as Simple as Taking a Photo")
     |> assign(:sim_state, :idle)
     |> assign(:sim_progress, 0)
     |> assign(:sim_transaction, nil)}
  end

  @impl true
  def handle_event("start_sim", _params, socket) do
    # Start scanning and schedule advancement to verifying
    Process.send_after(self(), :advance_sim, 1500)
    {:noreply, assign(socket, sim_state: :scanning, sim_progress: 0)}
  end

  @impl true
  def handle_event("reset_sim", _params, socket) do
    {:noreply, assign(socket, sim_state: :idle, sim_progress: 0, sim_transaction: nil)}
  end

  @impl true
  def handle_info(:advance_sim, socket) do
    case socket.assigns.sim_state do
      :scanning ->
        Process.send_after(self(), :advance_sim, 1500)
        {:noreply, assign(socket, sim_state: :verifying, sim_progress: 30)}

      :verifying ->
        Process.send_after(self(), :advance_sim, 1500)
        {:noreply, assign(socket, sim_state: :settling, sim_progress: 60)}

      :settling ->
        transaction = %{
          id: "TXN-#{:rand.uniform(99999)}",
          amount: "GHS 45.00",
          merchant: "Organic Garden Ltd.",
          timestamp: DateTime.utc_now() |> Calendar.strftime("%H:%M:%S")
        }
        {:noreply, assign(socket, sim_state: :completed, sim_progress: 100, sim_transaction: transaction)}

      _ ->
        {:noreply, socket}
    end
  end
end
