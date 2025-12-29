defmodule InsurLedger.Merchants do
  @moduledoc """
  The Merchants context manages merchant entities and their hierarchy.

  Hierarchy:
  - Merchant: The business entity that accepts payments
  - Location: A physical store/branch of the merchant
  - Terminal: A specific payment acceptance point (QR code, POS, etc.)

  This context handles:
  - Merchant registration and verification
  - Location and terminal management
  - Status management (suspension, deactivation)
  - Terminal lookup for QR code payment validation
  """

  import Ecto.Query
  alias InsurLedger.Repo
  alias InsurLedger.Ledger
  alias InsurLedger.Merchants.{Merchant, Location, Terminal}
  alias InsurLedger.Webhooks

  require Logger

  # ============================================================================
  # Merchant Functions
  # ============================================================================

  @doc """
  Creates a new merchant with an associated settlement ledger account.

  ## Parameters
  - attrs: Map containing :business_name, :business_type, :owner_id, :owner_phone, etc.

  ## Returns
  - {:ok, merchant} on success
  - {:error, changeset} on validation failure
  """
  def create_merchant(attrs) do
    Repo.transaction(fn ->
      with {:ok, merchant} <- create_merchant_record(attrs),
           {:ok, settlement_account} <- create_settlement_account(merchant),
           {:ok, merchant} <- link_settlement_account(merchant, settlement_account) do
        merchant
      else
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
  end

  defp create_merchant_record(attrs) do
    %Merchant{}
    |> Merchant.create_changeset(attrs)
    |> Repo.insert()
  end

  defp create_settlement_account(merchant) do
    # Generate unique account code for merchant settlement
    code = "MERCH-SETTLE-#{merchant.merchant_code}"

    Ledger.create_account(%{
      code: code,
      name: "Settlement - #{merchant.business_name}",
      account_type: :liability,
      currency: "GHS"
    })
  end

  defp link_settlement_account(merchant, account) do
    merchant
    |> Merchant.settlement_account_changeset(account.id)
    |> Repo.update()
  end

  @doc """
  Gets a merchant by ID.
  """
  def get_merchant(id) do
    Repo.get(Merchant, id)
  end

  @doc """
  Gets a merchant by ID, raising if not found.
  """
  def get_merchant!(id) do
    Repo.get!(Merchant, id)
  end

  @doc """
  Lists all merchants.

  ## Options
  - :limit - Maximum number of merchants to return (default: 100)
  - :status - Filter by status (:active, :pending_verification, :suspended)
  """
  def list_merchants(opts \\ []) do
    limit = Keyword.get(opts, :limit, 100)
    status = Keyword.get(opts, :status)

    query = from m in Merchant,
      order_by: [desc: m.inserted_at],
      limit: ^limit

    query =
      if status do
        where(query, [m], m.status == ^status)
      else
        query
      end

    Repo.all(query)
  end

  @doc """
  Gets a merchant by merchant_code.

  ## Returns
  - {:ok, merchant} if found
  - {:error, :not_found} if not found
  """
  def get_merchant_by_code(code) do
    case Repo.get_by(Merchant, merchant_code: code) do
      nil -> {:error, :not_found}
      merchant -> {:ok, merchant}
    end
  end

  @doc """
  Lists all merchants for a given owner.
  """
  def list_merchants_for_owner(owner_id) do
    Merchant
    |> where([m], m.owner_id == ^owner_id)
    |> Repo.all()
  end

  @doc """
  Verifies a merchant, transitioning from pending_verification to active.
  """
  def verify_merchant(%Merchant{} = merchant) do
    merchant
    |> Merchant.verify_changeset()
    |> Repo.update()
  end

  @doc """
  Suspends a merchant with a reason.
  """
  def suspend_merchant(%Merchant{} = merchant, reason) do
    merchant
    |> Merchant.suspend_changeset(reason)
    |> Repo.update()
  end

  @doc """
  Reactivates a suspended merchant.
  """
  def reactivate_merchant(%Merchant{} = merchant) do
    merchant
    |> Merchant.reactivate_changeset()
    |> Repo.update()
  end

  @doc """
  Updates merchant settings including contact info, API settings, and limits.

  ## Parameters
  - merchant: The merchant struct to update
  - attrs: Map containing settings fields:
    - business_name: Business display name
    - owner_email: Contact email
    - owner_phone: Contact phone
    - webhook_url: URL for receiving webhook events
    - callback_url: URL for payment callbacks
    - daily_limit: Maximum daily transaction amount in pesewas
    - per_transaction_limit: Maximum single transaction amount in pesewas
    - notifications_enabled: Master notification toggle
    - email_notifications: Email notification preference
    - sms_notifications: SMS notification preference

  ## Returns
  - {:ok, merchant} on success
  - {:error, changeset} on validation failure
  """
  def update_merchant_settings(%Merchant{} = merchant, attrs) do
    merchant
    |> Merchant.settings_changeset(attrs)
    |> Repo.update()
  end

  # ============================================================================
  # Location Functions
  # ============================================================================

  @doc """
  Creates a new location for a merchant.

  ## Parameters
  - merchant: The parent merchant struct
  - attrs: Map containing :name, :address, :city, :region, :latitude, :longitude

  ## Returns
  - {:ok, location} on success
  - {:error, changeset} on validation failure
  """
  def create_location(%Merchant{} = merchant, attrs) do
    %Location{}
    |> Location.create_changeset(merchant, attrs)
    |> Repo.insert()
  end

  @doc """
  Gets a location by ID.
  """
  def get_location(id) do
    Repo.get(Location, id)
  end

  @doc """
  Gets a location by ID, raising if not found.
  """
  def get_location!(id) do
    Repo.get!(Location, id)
  end

  @doc """
  Lists all locations for a merchant.
  """
  def list_merchant_locations(%Merchant{} = merchant) do
    Location
    |> where([l], l.merchant_id == ^merchant.id)
    |> Repo.all()
  end

  @doc """
  Deactivates a location.
  """
  def deactivate_location(%Location{} = location) do
    location
    |> Location.deactivate_changeset()
    |> Repo.update()
  end

  @doc """
  Activates a location.
  """
  def activate_location(%Location{} = location) do
    location
    |> Location.activate_changeset()
    |> Repo.update()
  end

  # ============================================================================
  # Terminal Functions
  # ============================================================================

  @doc """
  Creates a new terminal for a location.

  ## Parameters
  - location: The parent location struct
  - attrs: Map containing :name, :terminal_type

  ## Returns
  - {:ok, terminal} on success
  - {:error, changeset} on validation failure
  """
  def create_terminal(%Location{} = location, attrs) do
    %Terminal{}
    |> Terminal.create_changeset(location, attrs)
    |> Repo.insert()
    |> case do
      {:ok, terminal} ->
        # Preload location with merchant for webhook dispatch
        terminal = Repo.preload(terminal, location: :merchant)
        dispatch_terminal_webhook(terminal, "terminal.created")
        {:ok, terminal}

      error ->
        error
    end
  end

  @doc """
  Gets a terminal by primary key (id).
  """
  def get_terminal(id) do
    Repo.get(Terminal, id)
  end

  @doc """
  Gets a terminal by its terminal_id (the generated unique identifier like "TRM...").

  ## Returns
  - {:ok, terminal} with preloaded location and merchant
  - {:error, :not_found} if not found
  """
  def get_terminal_by_id(terminal_id) do
    query =
      from t in Terminal,
        where: t.terminal_id == ^terminal_id,
        preload: [location: :merchant]

    case Repo.one(query) do
      nil -> {:error, :not_found}
      terminal -> {:ok, terminal}
    end
  end

  @doc """
  Lists all terminals for a location.
  """
  def list_location_terminals(%Location{} = location) do
    Terminal
    |> where([t], t.location_id == ^location.id)
    |> Repo.all()
  end

  @doc """
  Deactivates a terminal.
  """
  def deactivate_terminal(%Terminal{} = terminal) do
    terminal
    |> Terminal.deactivate_changeset()
    |> Repo.update()
  end

  @doc """
  Activates a terminal.
  """
  def activate_terminal(%Terminal{} = terminal) do
    terminal
    |> Terminal.activate_changeset()
    |> Repo.update()
  end

  @doc """
  Suspends a terminal with a reason.
  """
  def suspend_terminal(%Terminal{} = terminal, reason) do
    terminal
    |> Terminal.suspend_changeset(reason)
    |> Repo.update()
  end

  # ============================================================================
  # QR Payment Validation Functions
  # ============================================================================

  @doc """
  Gets a terminal with its full merchant hierarchy for QR payment validation.

  This is the primary lookup function used when processing a QR code payment.
  It validates that:
  - The terminal exists and is active
  - The merchant is not suspended

  ## Parameters
  - terminal_id: The unique terminal identifier (e.g., "TRM...")

  ## Returns
  - {:ok, %{terminal: terminal, location: location, merchant: merchant}}
  - {:error, :not_found} if terminal doesn't exist
  - {:error, :terminal_inactive} if terminal is not active
  - {:error, :merchant_suspended} if merchant is suspended
  """
  def get_terminal_with_merchant(terminal_id) do
    query =
      from t in Terminal,
        where: t.terminal_id == ^terminal_id,
        join: l in assoc(t, :location),
        join: m in assoc(l, :merchant),
        preload: [location: {l, merchant: m}]

    case Repo.one(query) do
      nil ->
        {:error, :not_found}

      terminal ->
        merchant = terminal.location.merchant
        location = terminal.location

        cond do
          merchant.status == :suspended ->
            {:error, :merchant_suspended}

          terminal.status != :active ->
            {:error, :terminal_inactive}

          true ->
            {:ok, %{terminal: terminal, location: location, merchant: merchant}}
        end
    end
  end

  # ============================================================================
  # Webhook Integration
  # ============================================================================

  defp dispatch_terminal_webhook(terminal, event_type) do
    merchant_id = terminal.location.merchant.id
    payload = build_terminal_webhook_payload(terminal, event_type)

    case Webhooks.dispatch_event(event_type, merchant_id, terminal.id, payload) do
      {:ok, count} when count > 0 ->
        Logger.info("[Merchants] Dispatched #{event_type} webhook for terminal #{terminal.terminal_id} to #{count} endpoints")

      {:ok, 0} ->
        # No endpoints subscribed to this event, that's fine
        :ok
    end
  end

  defp build_terminal_webhook_payload(terminal, event_type) do
    %{
      event: event_type,
      terminal: %{
        id: terminal.id,
        terminal_id: terminal.terminal_id,
        name: terminal.name,
        terminal_type: to_string(terminal.terminal_type),
        status: to_string(terminal.status),
        location_id: terminal.location_id,
        created_at: terminal.inserted_at
      },
      location: %{
        id: terminal.location.id,
        name: terminal.location.name,
        address: terminal.location.address
      },
      merchant_id: terminal.location.merchant.id,
      occurred_at: DateTime.utc_now() |> DateTime.to_iso8601()
    }
  end
end
