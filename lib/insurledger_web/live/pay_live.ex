defmodule InsurLedgerWeb.PayLive do
  @moduledoc """
  Customer-facing payment page for scanned QR codes.

  When a customer scans a QR code with their phone camera, they are directed
  to this page. The page:
  1. Decodes the QR payload from the URL
  2. Validates the QR code (signature, expiration, merchant status)
  3. Displays payment details
  4. Allows the customer to proceed with payment
  """

  use InsurLedgerWeb, :live_view

  alias InsurLedger.QR

  @impl true
  def mount(%{"p" => encoded_payload}, _session, socket) do
    case process_qr_payload(encoded_payload) do
      {:ok, qr_info} ->
        {:ok,
         socket
         |> assign(:page_title, "Pay #{qr_info.merchant.business_name}")
         |> assign(:qr_info, qr_info)
         |> assign(:error, nil)
         |> assign(:loading, false)}

      {:error, reason} ->
        {:ok,
         socket
         |> assign(:page_title, "Payment Error")
         |> assign(:qr_info, nil)
         |> assign(:error, error_message(reason))
         |> assign(:loading, false)}
    end
  end

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Invalid QR Code")
     |> assign(:qr_info, nil)
     |> assign(:error, "No payment information provided. Please scan a valid QR code.")
     |> assign(:loading, false)}
  end

  defp process_qr_payload(encoded_payload) do
    with {:ok, payload} <- QR.url_to_payload(encoded_payload),
         {:ok, validation} <- QR.validate_qr(payload) do
      {:ok, validation}
    end
  end

  defp error_message(:invalid_encoding), do: "Invalid QR code format. Please try scanning again."

  defp error_message(:invalid_payload),
    do: "This QR code is not valid. Please try a different one."

  defp error_message(:invalid_signature),
    do: "This QR code has been tampered with and cannot be used."

  defp error_message(:expired),
    do: "This QR code has expired. Please request a new one from the merchant."

  defp error_message(:terminal_not_found), do: "The merchant terminal was not found."
  defp error_message(:terminal_inactive), do: "This terminal is currently inactive."
  defp error_message(:merchant_suspended), do: "This merchant is currently unavailable."
  defp error_message(_), do: "Unable to process this QR code. Please try again."

  @impl true
  def render(assigns) do
    ~H"""
    <div class="min-h-screen bg-base-200 flex items-center justify-center p-4">
      <div class="w-full max-w-md">
        <%= if @error do %>
          <.error_card error={@error} />
        <% else %>
          <.payment_card qr_info={@qr_info} />
        <% end %>
      </div>
    </div>
    """
  end

  defp error_card(assigns) do
    ~H"""
    <div class="glass-card p-8 text-center">
      <div class="w-16 h-16 mx-auto mb-4 rounded-full bg-error/10 flex items-center justify-center">
        <.icon name="hero-exclamation-triangle" class="w-8 h-8 text-error" />
      </div>
      <h1 class="text-xl font-bold text-base-content mb-2">Payment Error</h1>
      <p class="text-base-content/70 mb-6">{@error}</p>
      <a href="/" class="btn btn-primary">
        Return Home
      </a>
    </div>
    """
  end

  defp payment_card(assigns) do
    ~H"""
    <div class="glass-card overflow-hidden">
      <!-- Merchant Header -->
      <div class="bg-primary/10 p-6 text-center border-b border-base-content/10">
        <div class="w-16 h-16 mx-auto mb-3 rounded-full bg-primary/20 flex items-center justify-center">
          <.icon name="hero-building-storefront" class="w-8 h-8 text-primary" />
        </div>
        <h1 class="text-xl font-bold text-base-content">
          {@qr_info.merchant.business_name}
        </h1>
        <p class="text-sm text-base-content/60 mt-1">
          {@qr_info.terminal.name}
        </p>
      </div>
      
    <!-- Payment Details -->
      <div class="p-6 space-y-4">
        <%= if @qr_info.parsed.type == :dynamic do %>
          <!-- Dynamic QR with preset amount -->
          <div class="text-center py-4">
            <p class="text-sm text-base-content/60 mb-1">Amount to Pay</p>
            <p class="text-4xl font-bold text-primary">
              GH₵ {format_amount(@qr_info.parsed.amount)}
            </p>
            <%= if @qr_info.parsed.reference && @qr_info.parsed.reference != "" do %>
              <p class="text-sm text-base-content/60 mt-2">
                Ref: {@qr_info.parsed.reference}
              </p>
            <% end %>
          </div>
        <% else %>
          <!-- Static QR - customer enters amount -->
          <div class="text-center py-4">
            <p class="text-sm text-base-content/60 mb-3">Enter Payment Amount</p>
            <form phx-submit="set-amount" class="space-y-4">
              <div class="form-control">
                <label class="input-group input-group-lg justify-center">
                  <span class="bg-base-300">GH₵</span>
                  <input
                    type="text"
                    name="amount"
                    placeholder="0.00"
                    class="input input-bordered input-lg w-32 text-center text-2xl font-bold"
                    inputmode="decimal"
                    pattern="^\d+(\.\d{1,2})?$"
                    required
                  />
                </label>
              </div>
            </form>
          </div>
        <% end %>
        
    <!-- Security Badge -->
        <div class="flex items-center justify-center gap-2 text-sm text-base-content/60">
          <.icon name="hero-shield-check" class="w-4 h-4 text-success" />
          <span>Secure Payment via InsurLedger</span>
        </div>
        
    <!-- Payment Button -->
        <button
          type="button"
          class="btn btn-primary btn-lg w-full gap-2"
          phx-click="proceed-to-payment"
        >
          <.icon name="hero-credit-card" class="w-5 h-5" />
          {if @qr_info.parsed.type == :dynamic, do: "Pay Now", else: "Continue"}
        </button>
        
    <!-- Merchant Info -->
        <div class="pt-4 border-t border-base-content/10">
          <div class="flex items-center justify-between text-sm text-base-content/60">
            <span>Merchant Code</span>
            <span class="font-mono">{@qr_info.merchant.merchant_code}</span>
          </div>
          <div class="flex items-center justify-between text-sm text-base-content/60 mt-2">
            <span>Terminal</span>
            <span class="font-mono">{String.slice(@qr_info.terminal.terminal_id, 0..7)}...</span>
          </div>
        </div>
      </div>
      
    <!-- Footer -->
      <div class="bg-base-200/50 px-6 py-4 text-center">
        <p class="text-xs text-base-content/50">
          Powered by <span class="font-semibold text-primary">InsurLedger</span>
        </p>
      </div>
    </div>
    """
  end

  @impl true
  def handle_event("set-amount", %{"amount" => _amount_str}, socket) do
    # TODO: Store amount and proceed to payment flow
    {:noreply, socket}
  end

  def handle_event("proceed-to-payment", _params, socket) do
    # TODO: Redirect to actual payment flow with mobile money integration
    {:noreply,
     socket
     |> put_flash(:info, "Payment flow coming soon!")}
  end

  # ============================================================================
  # Helper Functions
  # ============================================================================

  defp format_amount(amount) when is_integer(amount) do
    cedis = amount / 100
    :erlang.float_to_binary(cedis, decimals: 2)
  end

  defp format_amount(%Decimal{} = amount) do
    Decimal.to_string(amount, :normal)
  end

  defp format_amount(_), do: "0.00"
end
