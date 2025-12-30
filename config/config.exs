# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :insurledger,
  ecto_repos: [InsurLedger.Repo],
  generators: [timestamp_type: :utc_datetime]

# Configure the endpoint
config :insurledger, InsurLedgerWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: InsurLedgerWeb.ErrorHTML, json: InsurLedgerWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: InsurLedger.PubSub,
  live_view: [signing_salt: "EoTtGmCG"]

# Configure the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
config :insurledger, InsurLedger.Mailer, adapter: Swoosh.Adapters.Local

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  insurledger: [
    args:
      ~w(js/app.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.1.12",
  insurledger: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__)
  ]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# ===========================================
# OBAN - Background Job Processing
# ===========================================
# Postgres-backed job queue for payment reconciliation, webhooks, notifications
config :insurledger, Oban,
  repo: InsurLedger.Repo,
  plugins: [
    # Prune completed jobs after 7 days
    {Oban.Plugins.Pruner, max_age: 60 * 60 * 24 * 7},
    # Rescue orphaned jobs (critical for "zombie transaction" handling)
    {Oban.Plugins.Lifeline, rescue_after: :timer.minutes(30)},
    # Scheduled jobs for reconciliation
    {Oban.Plugins.Cron,
     crontab: [
       # Expire stale payment intents every 5 minutes
       {"*/5 * * * *", InsurLedger.Workers.ExpireIntentsWorker}
       # TODO: Step 9 - Enable these workers after implementation
       # {"*/10 * * * *", InsurLedger.Workers.ReconciliationWorker},
       # {"0 2 * * *", InsurLedger.Workers.LedgerAuditWorker}
     ]}
  ],
  queues: [
    default: 10,
    webhooks: 5,
    commissions: 5,
    reconciliation: 2,
    notifications: 20,
    critical: 3
  ]

# ===========================================
# GUARDIAN - JWT Authentication
# ===========================================
# Agent Mobile API Guardian (for insurance agents)
config :insurledger, InsurLedger.Guardian,
  issuer: "insurledger",
  # Secret key - will be overridden in runtime.exs for production
  secret_key: "dev-guardian-secret-do-not-use-in-production-min-32-chars",
  # Token settings
  token_ttl: %{
    "access" => {1, :hour},
    "refresh" => {30, :days}
  },
  allowed_algos: ["HS256"]

# ===========================================
# MONEY - Currency Configuration
# ===========================================
# Ghana Cedi (GHS) as default currency
# All amounts stored in pesewas (1 GHS = 100 pesewas)
config :money,
  default_currency: :GHS,
  separator: ",",
  delimiter: ".",
  symbol: "GH₵",
  symbol_on_right: false,
  symbol_space: false

# ===========================================
# HAMMER - Rate Limiting Configuration
# ===========================================
# ETS-backed rate limiting for API endpoints
# Scales to 1M+ users without Redis
config :hammer,
  backend: {Hammer.Backend.ETS, [
    expiry_ms: 60_000 * 60 * 2,   # 2 hour expiry for rate limit buckets
    cleanup_interval_ms: 60_000 * 10  # Cleanup every 10 minutes
  ]}

# ===========================================
# INSURLEDGER - Application Configuration
# ===========================================
config :insurledger,
  # QR Code Configuration
  qr_version: 1,
  qr_expiry_seconds: 300,
  # Base URL for QR payment links (phone cameras recognize URLs)
  # Override in runtime.exs for production with: QR_PAYMENT_URL
  qr_payment_url: "http://localhost:4000/pay",
  # P2P QR signing secret (development default - overridden in test.exs and runtime.exs)
  p2p_qr_signing_secret: "dev-p2p-signing-secret-do-not-use-in-production-123456789",

  # Risk & Limits (in pesewas - 1 GHS = 100 pesewas)
  # These are defaults, can be overridden per user/merchant
  risk: [
    # 10,000 GHS
    max_transaction_amount: 1_000_000,
    # 50,000 GHS
    max_daily_amount: 5_000_000,
    max_daily_transactions: 50,
    # 500 GHS - require verification above this
    device_trust_threshold: 50_000,
    pin_lockout_attempts: 5,
    # 30 minutes in seconds
    pin_lockout_duration: 30 * 60
  ],

  # Phone number format (Ghana)
  phone_regex: ~r/^\+233[0-9]{9}$/,
  phone_country_code: "+233"

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
