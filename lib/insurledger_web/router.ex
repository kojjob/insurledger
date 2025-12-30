defmodule InsurLedgerWeb.Router do
  use InsurLedgerWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {InsurLedgerWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  # Agent Mobile API pipeline with JWT authentication
  # Used by the Flutter mobile app for authenticated agent operations
  pipeline :agent_api do
    plug :accepts, ["json"]
    plug InsurLedgerWeb.Plugs.AgentAuth
  end

  # Health check endpoints (no authentication required)
  # Used by load balancers, Kubernetes probes, and monitoring systems
  scope "/health", InsurLedgerWeb do
    pipe_through :api

    get "/", HealthController, :index
    get "/ready", HealthController, :ready
    get "/detailed", HealthController, :detailed
  end

  # Webhook endpoints (authenticated via signature verification)
  # These endpoints receive callbacks from external payment providers
  scope "/webhooks", InsurLedgerWeb.Webhooks do
    pipe_through :api

    # Paystack payment webhooks
    # Signature verified in controller using x-paystack-signature header
    post "/paystack", PaystackController, :handle

    # Smile Identity KYC webhooks
    # Signature verified in controller using x-smile-signature header
    post "/smile-identity", SmileIdentityController, :handle
  end

  scope "/", InsurLedgerWeb do
    pipe_through :browser

    get "/", PageController, :home
    live "/simulator", HomeLive, :index

    # Customer-facing payment page for scanned QR codes
    # Phone cameras open this URL when scanning InsurLedger QR codes
    live "/pay", PayLive, :index
  end

  # Merchant Console (LiveView)
  scope "/merchant", InsurLedgerWeb.MerchantConsole do
    pipe_through :browser

    live_session :merchant_console, layout: {InsurLedgerWeb.Layouts, :console} do
      live "/dashboard", DashboardLive, :index
      live "/dashboard/:merchant_id", DashboardLive, :show
      live "/transactions/:merchant_id", TransactionsLive, :index
      live "/settlements/:merchant_id", SettlementsLive, :index
      live "/analytics/:merchant_id", AnalyticsLive, :index
      live "/qr-codes/:merchant_id", QRCodesLive, :index
      live "/exports/:merchant_id", ExportsLive, :index
      live "/settings/:merchant_id", SettingsLive, :index
    end
  end

  # Broker Console (LiveView)
  # Used by insurance brokers to manage agents, view commissions, and oversee policies
  scope "/broker", InsurLedgerWeb.BrokerConsole do
    pipe_through :browser

    live_session :broker_console, layout: {InsurLedgerWeb.Layouts, :broker_console} do
      live "/dashboard", DashboardLive, :index
      live "/dashboard/:broker_id", DashboardLive, :show
      live "/agents/:broker_id", AgentsLive, :index
      live "/agents/:broker_id/:agent_id", AgentDetailLive, :show
      live "/commissions/:broker_id", CommissionsLive, :index
      live "/policies/:broker_id", PoliciesLive, :index
      live "/settings/:broker_id", SettingsLive, :index
    end
  end

  # API endpoints with dev auth
  scope "/api", InsurLedgerWeb.Api do
    pipe_through [:api, InsurLedgerWeb.Plugs.DevAuth]

    # P2P endpoints
    scope "/p2p", P2P do
      # Profile management
      get "/profile", ProfileController, :show
      patch "/profile", ProfileController, :update
      get "/profile/qr", ProfileController, :qr
      post "/profile/qr", ProfileController, :create_qr
      post "/profile/regenerate-qr", ProfileController, :regenerate_qr
      get "/profile/lookup", ProfileController, :lookup

      # Transfer intents
      resources "/intents", IntentController, only: [:index, :show, :create]
      post "/intents/:id/confirm", IntentController, :confirm
      post "/intents/:id/cancel", IntentController, :cancel

      # Transfer history
      get "/transfers", TransferController, :index
    end

    # Customer QR Payment endpoints
    scope "/customer", Customer do
      # QR Code scanning
      post "/qr/scan", QRController, :scan

      # Payment operations
      resources "/payments", PaymentController, only: [:index, :create]
      post "/payments/:id/confirm", PaymentController, :confirm

      # Balance and transactions
      get "/balance", BalanceController, :show
      get "/balance/history", BalanceController, :history
    end
  end

  # =============================================================================
  # Agent Mobile API (v1)
  # Used by the Flutter mobile app for insurance agents
  # =============================================================================

  # Public Agent API routes (no authentication required)
  # Used for registration, login, and invitation acceptance
  scope "/api/v1/agent/auth", InsurLedgerWeb.Api.V1 do
    pipe_through :api

    # Agent registration (self-signup with broker code)
    post "/register", AuthController, :register

    # Agent login with email/phone and password
    post "/login", AuthController, :login

    # Accept invitation from broker
    post "/accept-invite", AuthController, :accept_invitation

    # Refresh access token using refresh token
    post "/refresh", AuthController, :refresh_token
  end

  # Protected Agent API routes (JWT authentication required)
  # All endpoints require valid Bearer token in Authorization header
  scope "/api/v1/agent", InsurLedgerWeb.Api.V1 do
    pipe_through :agent_api

    # Logout (requires authentication)
    post "/auth/logout", AuthController, :logout

    # Agent profile management
    get "/profile", ProfileController, :show
    patch "/profile", ProfileController, :update
    get "/profile/stats", ProfileController, :stats

    # Dashboard with summary stats
    get "/dashboard", DashboardController, :index

    # Policy management (CRUD)
    resources "/policies", PolicyController, only: [:index, :show, :create, :update]
    post "/policies/:id/payment", PolicyController, :initiate_payment

    # Commission tracking
    get "/commissions", CommissionController, :index
    get "/commissions/summary", CommissionController, :summary
    get "/commissions/trend", CommissionController, :trend
    get "/commissions/:id", CommissionController, :show

    # KYC verification
    post "/kyc/initiate", KYCController, :initiate
    get "/kyc/status", KYCController, :status
  end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:insurledger, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: InsurLedgerWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end
end
