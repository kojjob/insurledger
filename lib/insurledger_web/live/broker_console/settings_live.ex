defmodule InsurLedgerWeb.BrokerConsole.SettingsLive do
  @moduledoc """
  LiveView for broker settings management.

  Allows brokers to update their profile, commission settings,
  and bank details for commission payouts.
  """
  use InsurLedgerWeb, :live_view

  alias InsurLedger.BrokerConsole
  alias InsurLedger.Insurance.Brokers
  alias InsurLedgerWeb.BrokerLayout

  # Ghana banks for the bank code dropdown
  @ghana_banks [
    {"Access Bank Ghana", "280"},
    {"Absa Bank Ghana", "030"},
    {"Agricultural Development Bank", "080"},
    {"Bank of Africa Ghana", "210"},
    {"Cal Bank", "140"},
    {"Consolidated Bank Ghana", "340"},
    {"Ecobank Ghana", "130"},
    {"Fidelity Bank Ghana", "240"},
    {"First Atlantic Bank", "170"},
    {"First National Bank Ghana", "330"},
    {"GCB Bank", "040"},
    {"Guaranty Trust Bank Ghana", "230"},
    {"National Investment Bank", "050"},
    {"OmniBSIC Bank Ghana", "350"},
    {"Prudential Bank", "180"},
    {"Republic Bank Ghana", "200"},
    {"Société Générale Ghana", "090"},
    {"Stanbic Bank Ghana", "190"},
    {"Standard Chartered Bank Ghana", "020"},
    {"United Bank for Africa Ghana", "060"},
    {"Zenith Bank Ghana", "120"}
  ]

  # ============================================================================
  # Mount & Handle Params
  # ============================================================================

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> assign(:loading, true)
      |> assign(:active_section, :profile)
      |> assign(:editing, nil)
      |> assign(:saving, false)
      |> assign(:ghana_banks, @ghana_banks)

    {:ok, socket}
  end

  @impl true
  def handle_params(%{"broker_id" => broker_id}, _uri, socket) do
    if connected?(socket) do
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
        balance = get_balance(broker)

        socket =
          socket
          |> assign(:loading, false)
          |> assign(:broker, broker)
          |> assign(:balance, balance)
          |> assign(:profile_form, to_form(profile_changeset(broker)))
          |> assign(:commission_form, to_form(commission_changeset(broker)))
          |> assign(:bank_form, to_form(bank_changeset(broker)))

        {:noreply, socket}

      {:error, _reason} ->
        {:noreply,
         socket
         |> put_flash(:error, "Broker not found")
         |> push_navigate(to: ~p"/broker/dashboard")}
    end
  end

  # ============================================================================
  # Handle Events
  # ============================================================================

  @impl true
  def handle_event("switch_section", %{"section" => section}, socket) do
    {:noreply, assign(socket, :active_section, String.to_existing_atom(section))}
  end

  def handle_event("edit", %{"section" => section}, socket) do
    {:noreply, assign(socket, :editing, String.to_existing_atom(section))}
  end

  def handle_event("cancel_edit", _params, socket) do
    broker = socket.assigns.broker

    socket =
      socket
      |> assign(:editing, nil)
      |> assign(:profile_form, to_form(profile_changeset(broker)))
      |> assign(:commission_form, to_form(commission_changeset(broker)))
      |> assign(:bank_form, to_form(bank_changeset(broker)))

    {:noreply, socket}
  end

  def handle_event("validate_profile", %{"broker" => params}, socket) do
    changeset =
      socket.assigns.broker
      |> profile_changeset(params)
      |> Map.put(:action, :validate)

    {:noreply, assign(socket, :profile_form, to_form(changeset))}
  end

  def handle_event("save_profile", %{"broker" => params}, socket) do
    socket = assign(socket, :saving, true)

    case Brokers.update_broker_settings(socket.assigns.broker, params) do
      {:ok, broker} ->
        socket =
          socket
          |> assign(:broker, broker)
          |> assign(:editing, nil)
          |> assign(:saving, false)
          |> assign(:profile_form, to_form(profile_changeset(broker)))
          |> put_flash(:info, "Profile updated successfully")

        {:noreply, socket}

      {:error, changeset} ->
        socket =
          socket
          |> assign(:saving, false)
          |> assign(:profile_form, to_form(changeset))
          |> put_flash(:error, "Failed to update profile")

        {:noreply, socket}
    end
  end

  def handle_event("validate_commission", %{"broker" => params}, socket) do
    changeset =
      socket.assigns.broker
      |> commission_changeset(params)
      |> Map.put(:action, :validate)

    {:noreply, assign(socket, :commission_form, to_form(changeset))}
  end

  def handle_event("save_commission", %{"broker" => params}, socket) do
    socket = assign(socket, :saving, true)

    case Brokers.update_broker_settings(socket.assigns.broker, params) do
      {:ok, broker} ->
        socket =
          socket
          |> assign(:broker, broker)
          |> assign(:editing, nil)
          |> assign(:saving, false)
          |> assign(:commission_form, to_form(commission_changeset(broker)))
          |> put_flash(:info, "Commission settings updated successfully")

        {:noreply, socket}

      {:error, changeset} ->
        socket =
          socket
          |> assign(:saving, false)
          |> assign(:commission_form, to_form(changeset))
          |> put_flash(:error, "Failed to update commission settings")

        {:noreply, socket}
    end
  end

  def handle_event("validate_bank", %{"broker" => params}, socket) do
    changeset =
      socket.assigns.broker
      |> bank_changeset(params)
      |> Map.put(:action, :validate)

    {:noreply, assign(socket, :bank_form, to_form(changeset))}
  end

  def handle_event("save_bank", %{"broker" => params}, socket) do
    socket = assign(socket, :saving, true)

    case Brokers.update_broker_bank_details(socket.assigns.broker, params) do
      {:ok, broker} ->
        socket =
          socket
          |> assign(:broker, broker)
          |> assign(:editing, nil)
          |> assign(:saving, false)
          |> assign(:bank_form, to_form(bank_changeset(broker)))
          |> put_flash(:info, "Bank details updated successfully")

        {:noreply, socket}

      {:error, changeset} ->
        socket =
          socket
          |> assign(:saving, false)
          |> assign(:bank_form, to_form(changeset))
          |> put_flash(:error, "Failed to update bank details")

        {:noreply, socket}
    end
  end

  # ============================================================================
  # Private Functions
  # ============================================================================

  defp get_balance(broker) do
    case Brokers.get_broker_balance(broker) do
      {:ok, balance} -> balance
      {:error, _} -> 0
    end
  end

  defp profile_changeset(broker, params \\ %{}) do
    types = %{
      business_name: :string,
      trading_name: :string,
      contact_phone: :string,
      contact_email: :string,
      address: :string
    }

    {broker, types}
    |> Ecto.Changeset.cast(params, Map.keys(types))
    |> Ecto.Changeset.validate_required([:business_name, :contact_phone, :contact_email])
    |> Ecto.Changeset.validate_format(:contact_email, ~r/@/)
  end

  defp commission_changeset(broker, params \\ %{}) do
    types = %{
      broker_commission_rate: :decimal,
      preferred_currency: :string
    }

    {broker, types}
    |> Ecto.Changeset.cast(params, Map.keys(types))
    |> Ecto.Changeset.validate_required([:broker_commission_rate, :preferred_currency])
    |> Ecto.Changeset.validate_number(:broker_commission_rate,
      greater_than_or_equal_to: 0,
      less_than_or_equal_to: 100
    )
    |> Ecto.Changeset.validate_inclusion(:preferred_currency, ["GHS", "NGN"])
  end

  defp bank_changeset(broker, params \\ %{}) do
    types = %{
      bank_code: :string,
      bank_account_number: :string,
      bank_account_name: :string
    }

    {broker, types}
    |> Ecto.Changeset.cast(params, Map.keys(types))
    |> Ecto.Changeset.validate_required([:bank_code, :bank_account_number, :bank_account_name])
  end

  defp format_currency(amount, currency) when is_integer(amount) do
    symbol = if currency == "NGN", do: "₦", else: "GH₵"
    major = div(amount, 100)
    minor = rem(amount, 100)
    "#{symbol}#{:erlang.float_to_binary(major + minor / 100, decimals: 2)}"
  end

  defp format_currency(_, _), do: "—"

  defp bank_name(bank_code, banks) do
    case Enum.find(banks, fn {_name, code} -> code == bank_code end) do
      {name, _} -> name
      nil -> bank_code || "Not set"
    end
  end

  # ============================================================================
  # Render
  # ============================================================================

  @impl true
  def render(assigns) do
    ~H"""
    <BrokerLayout.console broker_id={@broker_id} active_page={:settings}>
      <:page_title>Settings</:page_title>
      <:subtitle>Manage your broker profile and preferences</:subtitle>

      <:content>
        <%= if @loading do %>
          <.loading_skeleton />
        <% else %>
          <div class="grid grid-cols-1 lg:grid-cols-4 gap-6">
            <!-- Sidebar Navigation -->
            <div class="lg:col-span-1">
              <.settings_nav active_section={@active_section} />

              <!-- Account Status Card -->
              <.account_status_card broker={@broker} balance={@balance} />
            </div>

            <!-- Main Content -->
            <div class="lg:col-span-3">
              <%= case @active_section do %>
                <% :profile -> %>
                  <.profile_section
                    broker={@broker}
                    form={@profile_form}
                    editing={@editing == :profile}
                    saving={@saving}
                  />
                <% :commission -> %>
                  <.commission_section
                    broker={@broker}
                    form={@commission_form}
                    editing={@editing == :commission}
                    saving={@saving}
                  />
                <% :bank -> %>
                  <.bank_section
                    broker={@broker}
                    form={@bank_form}
                    editing={@editing == :bank}
                    saving={@saving}
                    ghana_banks={@ghana_banks}
                  />
                <% :integrations -> %>
                  <.integrations_section broker={@broker} />
              <% end %>
            </div>
          </div>
        <% end %>
      </:content>
    </BrokerLayout.console>
    """
  end

  # ============================================================================
  # Components
  # ============================================================================

  defp settings_nav(assigns) do
    ~H"""
    <ul class="menu bg-base-100 rounded-box shadow-sm mb-4">
      <li>
        <a
          phx-click="switch_section"
          phx-value-section="profile"
          class={@active_section == :profile && "active"}
        >
          <svg xmlns="http://www.w3.org/2000/svg" class="h-5 w-5" fill="none" viewBox="0 0 24 24" stroke="currentColor">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M16 7a4 4 0 11-8 0 4 4 0 018 0zM12 14a7 7 0 00-7 7h14a7 7 0 00-7-7z" />
          </svg>
          Business Profile
        </a>
      </li>
      <li>
        <a
          phx-click="switch_section"
          phx-value-section="commission"
          class={@active_section == :commission && "active"}
        >
          <svg xmlns="http://www.w3.org/2000/svg" class="h-5 w-5" fill="none" viewBox="0 0 24 24" stroke="currentColor">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M12 8c-1.657 0-3 .895-3 2s1.343 2 3 2 3 .895 3 2-1.343 2-3 2m0-8c1.11 0 2.08.402 2.599 1M12 8V7m0 1v8m0 0v1m0-1c-1.11 0-2.08-.402-2.599-1M21 12a9 9 0 11-18 0 9 9 0 0118 0z" />
          </svg>
          Commission Settings
        </a>
      </li>
      <li>
        <a
          phx-click="switch_section"
          phx-value-section="bank"
          class={@active_section == :bank && "active"}
        >
          <svg xmlns="http://www.w3.org/2000/svg" class="h-5 w-5" fill="none" viewBox="0 0 24 24" stroke="currentColor">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M3 10h18M7 15h1m4 0h1m-7 4h12a3 3 0 003-3V8a3 3 0 00-3-3H6a3 3 0 00-3 3v8a3 3 0 003 3z" />
          </svg>
          Bank Details
        </a>
      </li>
      <li>
        <a
          phx-click="switch_section"
          phx-value-section="integrations"
          class={@active_section == :integrations && "active"}
        >
          <svg xmlns="http://www.w3.org/2000/svg" class="h-5 w-5" fill="none" viewBox="0 0 24 24" stroke="currentColor">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M13.828 10.172a4 4 0 00-5.656 0l-4 4a4 4 0 105.656 5.656l1.102-1.101m-.758-4.899a4 4 0 005.656 0l4-4a4 4 0 00-5.656-5.656l-1.1 1.1" />
          </svg>
          Integrations
        </a>
      </li>
    </ul>
    """
  end

  defp account_status_card(assigns) do
    status_class =
      case assigns.broker.status do
        :active -> "badge-success"
        :pending_verification -> "badge-warning"
        :suspended -> "badge-error"
        _ -> "badge-ghost"
      end

    assigns = assign(assigns, :status_class, status_class)

    ~H"""
    <div class="card bg-base-100 shadow-sm">
      <div class="card-body">
        <h3 class="card-title text-sm font-medium text-base-content/60">Account Status</h3>

        <div class="space-y-3">
          <div class="flex items-center justify-between">
            <span class="text-sm">Status</span>
            <span class={"badge #{@status_class}"}>
              <%= String.replace(to_string(@broker.status), "_", " ") |> String.capitalize() %>
            </span>
          </div>

          <div class="flex items-center justify-between">
            <span class="text-sm">Broker Code</span>
            <span class="font-mono text-sm font-medium"><%= @broker.broker_code %></span>
          </div>

          <div class="divider my-1"></div>

          <div class="flex items-center justify-between">
            <span class="text-sm">Commission Balance</span>
            <span class="font-medium text-success">
              <%= format_currency(@balance, @broker.preferred_currency) %>
            </span>
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp profile_section(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow-sm">
      <div class="card-body">
        <div class="flex items-center justify-between mb-4">
          <div>
            <h2 class="card-title">Business Profile</h2>
            <p class="text-sm text-base-content/60">Your business information and contact details</p>
          </div>
          <%= if !@editing do %>
            <button phx-click="edit" phx-value-section="profile" class="btn btn-ghost btn-sm">
              <svg xmlns="http://www.w3.org/2000/svg" class="h-4 w-4" fill="none" viewBox="0 0 24 24" stroke="currentColor">
                <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M15.232 5.232l3.536 3.536m-2.036-5.036a2.5 2.5 0 113.536 3.536L6.5 21.036H3v-3.572L16.732 3.732z" />
              </svg>
              Edit
            </button>
          <% end %>
        </div>

        <%= if @editing do %>
          <.form for={@form} phx-change="validate_profile" phx-submit="save_profile" class="space-y-4">
            <div class="grid grid-cols-1 md:grid-cols-2 gap-4">
              <div class="form-control">
                <label class="label">
                  <span class="label-text font-medium">Business Name *</span>
                </label>
                <input
                  type="text"
                  name="broker[business_name]"
                  value={@form[:business_name].value}
                  class={"input input-bordered #{@form[:business_name].errors != [] && "input-error"}"}
                />
                <.error_tag errors={@form[:business_name].errors} />
              </div>

              <div class="form-control">
                <label class="label">
                  <span class="label-text font-medium">Trading Name</span>
                </label>
                <input
                  type="text"
                  name="broker[trading_name]"
                  value={@form[:trading_name].value}
                  class="input input-bordered"
                />
              </div>

              <div class="form-control">
                <label class="label">
                  <span class="label-text font-medium">Contact Phone *</span>
                </label>
                <input
                  type="tel"
                  name="broker[contact_phone]"
                  value={@form[:contact_phone].value}
                  class={"input input-bordered #{@form[:contact_phone].errors != [] && "input-error"}"}
                />
                <.error_tag errors={@form[:contact_phone].errors} />
              </div>

              <div class="form-control">
                <label class="label">
                  <span class="label-text font-medium">Contact Email *</span>
                </label>
                <input
                  type="email"
                  name="broker[contact_email]"
                  value={@form[:contact_email].value}
                  class={"input input-bordered #{@form[:contact_email].errors != [] && "input-error"}"}
                />
                <.error_tag errors={@form[:contact_email].errors} />
              </div>
            </div>

            <div class="form-control">
              <label class="label">
                <span class="label-text font-medium">Business Address</span>
              </label>
              <textarea
                name="broker[address]"
                rows="2"
                class="textarea textarea-bordered"
              ><%= @form[:address].value %></textarea>
            </div>

            <div class="flex justify-end gap-2 pt-4">
              <button type="button" phx-click="cancel_edit" class="btn btn-ghost">Cancel</button>
              <button type="submit" class="btn btn-primary" disabled={@saving}>
                <%= if @saving, do: "Saving...", else: "Save Changes" %>
              </button>
            </div>
          </.form>
        <% else %>
          <div class="grid grid-cols-1 md:grid-cols-2 gap-6">
            <div>
              <div class="text-sm text-base-content/60">Business Name</div>
              <div class="font-medium"><%= @broker.business_name %></div>
            </div>
            <div>
              <div class="text-sm text-base-content/60">Trading Name</div>
              <div class="font-medium"><%= @broker.trading_name || "—" %></div>
            </div>
            <div>
              <div class="text-sm text-base-content/60">Contact Phone</div>
              <div class="font-medium"><%= @broker.contact_phone %></div>
            </div>
            <div>
              <div class="text-sm text-base-content/60">Contact Email</div>
              <div class="font-medium"><%= @broker.contact_email %></div>
            </div>
            <div class="md:col-span-2">
              <div class="text-sm text-base-content/60">Business Address</div>
              <div class="font-medium"><%= @broker.address || "—" %></div>
            </div>
          </div>
        <% end %>
      </div>
    </div>
    """
  end

  defp commission_section(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow-sm">
      <div class="card-body">
        <div class="flex items-center justify-between mb-4">
          <div>
            <h2 class="card-title">Commission Settings</h2>
            <p class="text-sm text-base-content/60">Configure your commission rate and preferred currency</p>
          </div>
          <%= if !@editing do %>
            <button phx-click="edit" phx-value-section="commission" class="btn btn-ghost btn-sm">
              <svg xmlns="http://www.w3.org/2000/svg" class="h-4 w-4" fill="none" viewBox="0 0 24 24" stroke="currentColor">
                <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M15.232 5.232l3.536 3.536m-2.036-5.036a2.5 2.5 0 113.536 3.536L6.5 21.036H3v-3.572L16.732 3.732z" />
              </svg>
              Edit
            </button>
          <% end %>
        </div>

        <%= if @editing do %>
          <.form for={@form} phx-change="validate_commission" phx-submit="save_commission" class="space-y-4">
            <div class="grid grid-cols-1 md:grid-cols-2 gap-4">
              <div class="form-control">
                <label class="label">
                  <span class="label-text font-medium">Commission Rate (%)</span>
                </label>
                <input
                  type="number"
                  step="0.01"
                  min="0"
                  max="100"
                  name="broker[broker_commission_rate]"
                  value={@form[:broker_commission_rate].value}
                  class={"input input-bordered #{@form[:broker_commission_rate].errors != [] && "input-error"}"}
                />
                <label class="label">
                  <span class="label-text-alt">Percentage of agent's commission you receive</span>
                </label>
                <.error_tag errors={@form[:broker_commission_rate].errors} />
              </div>

              <div class="form-control">
                <label class="label">
                  <span class="label-text font-medium">Preferred Currency</span>
                </label>
                <select
                  name="broker[preferred_currency]"
                  class="select select-bordered"
                >
                  <option value="GHS" selected={@form[:preferred_currency].value == "GHS"}>
                    Ghana Cedis (GH₵)
                  </option>
                  <option value="NGN" selected={@form[:preferred_currency].value == "NGN"}>
                    Nigerian Naira (₦)
                  </option>
                </select>
              </div>
            </div>

            <div class="flex justify-end gap-2 pt-4">
              <button type="button" phx-click="cancel_edit" class="btn btn-ghost">Cancel</button>
              <button type="submit" class="btn btn-primary" disabled={@saving}>
                <%= if @saving, do: "Saving...", else: "Save Changes" %>
              </button>
            </div>
          </.form>
        <% else %>
          <div class="grid grid-cols-1 md:grid-cols-2 gap-6">
            <div>
              <div class="text-sm text-base-content/60">Commission Rate</div>
              <div class="font-medium text-2xl"><%= @broker.broker_commission_rate %>%</div>
              <div class="text-xs text-base-content/50 mt-1">
                You receive this percentage of each agent's commission
              </div>
            </div>
            <div>
              <div class="text-sm text-base-content/60">Preferred Currency</div>
              <div class="font-medium text-2xl">
                <%= if @broker.preferred_currency == "NGN", do: "₦ NGN", else: "GH₵ GHS" %>
              </div>
              <div class="text-xs text-base-content/50 mt-1">
                <%= if @broker.preferred_currency == "NGN", do: "Nigerian Naira", else: "Ghana Cedis" %>
              </div>
            </div>
          </div>
        <% end %>
      </div>
    </div>
    """
  end

  defp bank_section(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow-sm">
      <div class="card-body">
        <div class="flex items-center justify-between mb-4">
          <div>
            <h2 class="card-title">Bank Details</h2>
            <p class="text-sm text-base-content/60">Bank account for commission payouts via Paystack</p>
          </div>
          <%= if !@editing do %>
            <button phx-click="edit" phx-value-section="bank" class="btn btn-ghost btn-sm">
              <svg xmlns="http://www.w3.org/2000/svg" class="h-4 w-4" fill="none" viewBox="0 0 24 24" stroke="currentColor">
                <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M15.232 5.232l3.536 3.536m-2.036-5.036a2.5 2.5 0 113.536 3.536L6.5 21.036H3v-3.572L16.732 3.732z" />
              </svg>
              Edit
            </button>
          <% end %>
        </div>

        <%= if @editing do %>
          <.form for={@form} phx-change="validate_bank" phx-submit="save_bank" class="space-y-4">
            <div class="grid grid-cols-1 md:grid-cols-2 gap-4">
              <div class="form-control md:col-span-2">
                <label class="label">
                  <span class="label-text font-medium">Bank Name *</span>
                </label>
                <select
                  name="broker[bank_code]"
                  class={"select select-bordered #{@form[:bank_code].errors != [] && "select-error"}"}
                >
                  <option value="">Select a bank</option>
                  <%= for {name, code} <- @ghana_banks do %>
                    <option value={code} selected={@form[:bank_code].value == code}>
                      <%= name %>
                    </option>
                  <% end %>
                </select>
                <.error_tag errors={@form[:bank_code].errors} />
              </div>

              <div class="form-control">
                <label class="label">
                  <span class="label-text font-medium">Account Number *</span>
                </label>
                <input
                  type="text"
                  name="broker[bank_account_number]"
                  value={@form[:bank_account_number].value}
                  class={"input input-bordered #{@form[:bank_account_number].errors != [] && "input-error"}"}
                  placeholder="Enter account number"
                />
                <.error_tag errors={@form[:bank_account_number].errors} />
              </div>

              <div class="form-control">
                <label class="label">
                  <span class="label-text font-medium">Account Name *</span>
                </label>
                <input
                  type="text"
                  name="broker[bank_account_name]"
                  value={@form[:bank_account_name].value}
                  class={"input input-bordered #{@form[:bank_account_name].errors != [] && "input-error"}"}
                  placeholder="Enter account name"
                />
                <.error_tag errors={@form[:bank_account_name].errors} />
              </div>
            </div>

            <div class="alert alert-info">
              <svg xmlns="http://www.w3.org/2000/svg" class="h-5 w-5" fill="none" viewBox="0 0 24 24" stroke="currentColor">
                <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M13 16h-1v-4h-1m1-4h.01M21 12a9 9 0 11-18 0 9 9 0 0118 0z" />
              </svg>
              <span class="text-sm">
                Ensure your bank details are correct. Commission payouts will be sent to this account.
              </span>
            </div>

            <div class="flex justify-end gap-2 pt-4">
              <button type="button" phx-click="cancel_edit" class="btn btn-ghost">Cancel</button>
              <button type="submit" class="btn btn-primary" disabled={@saving}>
                <%= if @saving, do: "Saving...", else: "Save Bank Details" %>
              </button>
            </div>
          </.form>
        <% else %>
          <%= if @broker.bank_code do %>
            <div class="grid grid-cols-1 md:grid-cols-2 gap-6">
              <div>
                <div class="text-sm text-base-content/60">Bank Name</div>
                <div class="font-medium"><%= bank_name(@broker.bank_code, @ghana_banks) %></div>
              </div>
              <div>
                <div class="text-sm text-base-content/60">Account Number</div>
                <div class="font-medium font-mono">
                  <%= mask_account_number(@broker.bank_account_number) %>
                </div>
              </div>
              <div class="md:col-span-2">
                <div class="text-sm text-base-content/60">Account Name</div>
                <div class="font-medium"><%= @broker.bank_account_name %></div>
              </div>
            </div>
          <% else %>
            <div class="alert alert-warning">
              <svg xmlns="http://www.w3.org/2000/svg" class="h-5 w-5" fill="none" viewBox="0 0 24 24" stroke="currentColor">
                <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M12 9v2m0 4h.01m-6.938 4h13.856c1.54 0 2.502-1.667 1.732-3L13.732 4c-.77-1.333-2.694-1.333-3.464 0L3.34 16c-.77 1.333.192 3 1.732 3z" />
              </svg>
              <div>
                <h4 class="font-medium">Bank details required</h4>
                <p class="text-sm">Add your bank details to receive commission payouts.</p>
              </div>
              <button phx-click="edit" phx-value-section="bank" class="btn btn-sm btn-warning">
                Add Bank Details
              </button>
            </div>
          <% end %>
        <% end %>
      </div>
    </div>
    """
  end

  defp integrations_section(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow-sm">
      <div class="card-body">
        <h2 class="card-title mb-4">Integrations</h2>

        <!-- Paystack Integration -->
        <div class="border border-base-200 rounded-lg p-4">
          <div class="flex items-start justify-between">
            <div class="flex gap-4">
              <div class="w-12 h-12 bg-blue-100 rounded-lg flex items-center justify-center">
                <svg xmlns="http://www.w3.org/2000/svg" class="h-6 w-6 text-blue-600" fill="none" viewBox="0 0 24 24" stroke="currentColor">
                  <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M3 10h18M7 15h1m4 0h1m-7 4h12a3 3 0 003-3V8a3 3 0 00-3-3H6a3 3 0 00-3 3v8a3 3 0 003 3z" />
                </svg>
              </div>
              <div>
                <h3 class="font-medium">Paystack</h3>
                <p class="text-sm text-base-content/60">Payment processing and commission splits</p>
              </div>
            </div>
            <%= if @broker.paystack_subaccount_code do %>
              <span class="badge badge-success gap-1">
                <svg xmlns="http://www.w3.org/2000/svg" class="h-3 w-3" fill="none" viewBox="0 0 24 24" stroke="currentColor">
                  <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M5 13l4 4L19 7" />
                </svg>
                Connected
              </span>
            <% else %>
              <span class="badge badge-warning gap-1">
                <svg xmlns="http://www.w3.org/2000/svg" class="h-3 w-3" fill="none" viewBox="0 0 24 24" stroke="currentColor">
                  <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M12 8v4m0 4h.01M21 12a9 9 0 11-18 0 9 9 0 0118 0z" />
                </svg>
                Pending Setup
              </span>
            <% end %>
          </div>

          <%= if @broker.paystack_subaccount_code do %>
            <div class="mt-4 p-3 bg-base-200 rounded-lg">
              <div class="text-xs text-base-content/60">Subaccount Code</div>
              <div class="font-mono text-sm"><%= @broker.paystack_subaccount_code %></div>
            </div>
          <% else %>
            <div class="mt-4 p-3 bg-warning/10 rounded-lg">
              <p class="text-sm text-warning-content">
                Complete your bank details and verification to enable Paystack integration for automatic commission splits.
              </p>
            </div>
          <% end %>
        </div>

        <!-- Future Integrations Placeholder -->
        <div class="border border-base-200 border-dashed rounded-lg p-4 mt-4 opacity-50">
          <div class="flex items-center gap-4">
            <div class="w-12 h-12 bg-base-200 rounded-lg flex items-center justify-center">
              <svg xmlns="http://www.w3.org/2000/svg" class="h-6 w-6 text-base-content/30" fill="none" viewBox="0 0 24 24" stroke="currentColor">
                <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M12 6v6m0 0v6m0-6h6m-6 0H6" />
              </svg>
            </div>
            <div>
              <h3 class="font-medium text-base-content/50">More integrations coming soon</h3>
              <p class="text-sm text-base-content/40">Insurance APIs, SMS notifications, and more</p>
            </div>
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp error_tag(assigns) do
    ~H"""
    <%= if @errors != [] do %>
      <label class="label">
        <span class="label-text-alt text-error">
          <%= Enum.map(@errors, fn {msg, _opts} -> msg end) |> Enum.join(", ") %>
        </span>
      </label>
    <% end %>
    """
  end

  defp loading_skeleton(assigns) do
    ~H"""
    <div class="animate-pulse grid grid-cols-1 lg:grid-cols-4 gap-6">
      <div class="lg:col-span-1 space-y-4">
        <div class="bg-base-300 h-48 rounded-lg"></div>
        <div class="bg-base-300 h-32 rounded-lg"></div>
      </div>
      <div class="lg:col-span-3">
        <div class="bg-base-300 h-64 rounded-lg"></div>
      </div>
    </div>
    """
  end

  defp mask_account_number(nil), do: "—"

  defp mask_account_number(number) when is_binary(number) do
    len = String.length(number)

    if len > 4 do
      masked = String.duplicate("•", len - 4)
      last_four = String.slice(number, -4..-1//1)
      masked <> last_four
    else
      number
    end
  end
end
