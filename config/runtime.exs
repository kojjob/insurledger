import Config

# ===========================================
# SHIKA PRODUCTION RUNTIME CONFIGURATION
# ===========================================
# This file is executed for all environments, including during releases.
# It is executed after compilation and before the system starts.
#
# ## Environment Variables Reference
#
# Required for production:
#   DATABASE_URL          - PostgreSQL connection URL
#   SECRET_KEY_BASE       - Phoenix secret (mix phx.gen.secret)
#   GUARDIAN_SECRET_KEY   - JWT signing secret (mix guardian.gen.secret)
#   QR_SIGNING_SECRET     - QR code HMAC secret (mix phx.gen.secret 64)
#   P2P_QR_SIGNING_SECRET - P2P QR signing secret (mix phx.gen.secret 64)
#   PHX_HOST              - Production hostname
#
# Optional configuration:
#   PORT                  - HTTP port (default: 4000)
#   POOL_SIZE             - Database pool size (default: 10)
#   PHX_SERVER            - Enable HTTP server (required for releases)
#   ECTO_IPV6             - Enable IPv6 for database (true/1)
#   LOG_LEVEL             - Logging level (info, debug, warning, error)
#   DNS_CLUSTER_QUERY     - DNS-based cluster discovery
#
# Oban (Background Jobs):
#   OBAN_DEFAULT_CONCURRENCY     - Default queue workers (default: 10)
#   OBAN_WEBHOOK_CONCURRENCY     - Webhook queue workers (default: 5)
#   OBAN_RECONCILIATION_CONCURRENCY - Reconciliation workers (default: 2)
#
# Risk Limits:
#   MAX_TRANSACTION_AMOUNT  - Max single transaction (pesewas, default: 1000000)
#   MAX_DAILY_AMOUNT        - Max daily volume (pesewas, default: 5000000)
#   MAX_DAILY_TRANSACTIONS  - Max daily count (default: 50)
#
# SMS Providers (at least one required for OTP):
#   HUBTEL_CLIENT_ID, HUBTEL_CLIENT_SECRET, HUBTEL_SENDER_ID
#   AT_API_KEY, AT_USERNAME, AT_SENDER_ID
#
# Monitoring:
#   SENTRY_DSN - Sentry error tracking DSN

# ===========================================
# SERVER CONFIGURATION
# ===========================================
if System.get_env("PHX_SERVER") do
  config :insurledger, InsurLedgerWeb.Endpoint, server: true
end

# HTTP server configuration (Bandit adapter)
# Note: Bandit handles connection limits automatically via BEAM process limits
config :insurledger, InsurLedgerWeb.Endpoint,
  http: [
    port: String.to_integer(System.get_env("PORT", "4000"))
  ]

if config_env() == :prod do
  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      For example: ecto://USER:PASS@HOST/DATABASE
      """

  maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

  # ==========================================================================
  # DATABASE CONNECTION POOLING - Optimized for 1M+ Concurrent Users
  # ==========================================================================
  #
  # Pool Size Guidelines:
  #   - Small (1-2 cores): 10-20 connections
  #   - Medium (4-8 cores): 25-50 connections
  #   - Large (16+ cores): 50-100 connections
  #   - Formula: (cores * 2) + effective_spindle_count
  #
  # For managed PostgreSQL (RDS, Cloud SQL):
  #   - Check max_connections limit (typically 100-500)
  #   - Account for other connections (monitoring, migrations)
  #   - Reserve ~20% headroom for spikes
  #
  pool_size = String.to_integer(System.get_env("POOL_SIZE") || "20")

  # Enable SSL for production database connections (required for most cloud providers)
  ssl_enabled = System.get_env("DATABASE_SSL") in ~w(true 1)

  config :insurledger, InsurLedger.Repo,
    ssl: ssl_enabled,
    ssl_opts: if(ssl_enabled, do: [verify: :verify_none], else: []),
    url: database_url,
    pool_size: pool_size,

    # Queue configuration for high-load scenarios
    # queue_target: Target time for a connection to be checked out (ms)
    # queue_interval: How often to check queue time (ms)
    # If checkout takes > queue_target for > queue_interval, pool expands
    queue_target: 1000,
    queue_interval: 500,

    # Connection timeouts
    timeout: 15_000,           # Query timeout (15s)
    connect_timeout: 10_000,   # Connection establishment timeout (10s)
    ownership_timeout: 60_000, # For async operations (60s)

    # Performance optimizations
    prepare: :named,           # Use named prepared statements (faster repeated queries)

    # Socket options for reliability
    socket_options:
      [:keepalive] ++          # Prevent idle connection drops
      maybe_ipv6,

    # Telemetry for monitoring pool health
    telemetry_prefix: [:insurledger, :repo]

  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one by calling: mix phx.gen.secret
      """

  host = System.get_env("PHX_HOST") || "example.com"

  config :insurledger, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  config :insurledger, InsurLedgerWeb.Endpoint,
    url: [host: host, port: 443, scheme: "https"],
    http: [
      # Enable IPv6 and bind on all interfaces.
      # Set it to  {0, 0, 0, 0, 0, 0, 0, 1} for local network only access.
      # See the documentation on https://hexdocs.pm/bandit/Bandit.html#t:options/0
      # for details about using IPv6 vs IPv4 and loopback vs public addresses.
      ip: {0, 0, 0, 0, 0, 0, 0, 0}
    ],
    secret_key_base: secret_key_base

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :insurledger, InsurLedgerWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://hexdocs.pm/plug/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :insurledger, InsurLedgerWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.

  # ## Configuring the mailer
  #
  # In production you need to configure the mailer to use a different adapter.
  # Here is an example configuration for Mailgun:
  #
  #     config :insurledger, InsurLedger.Mailer,
  #       adapter: Swoosh.Adapters.Mailgun,
  #       api_key: System.get_env("MAILGUN_API_KEY"),
  #       domain: System.get_env("MAILGUN_DOMAIN")
  #
  # Most non-SMTP adapters require an API client. Swoosh supports Req, Hackney,
  # and Finch out-of-the-box. This configuration is typically done at
  # compile-time in your config/prod.exs:
  #
  #     config :swoosh, :api_client, Swoosh.ApiClient.Req
  #
  # See https://hexdocs.pm/swoosh/Swoosh.html#module-installation for details.

  # ===========================================
  # GUARDIAN - JWT Authentication Secret
  # ===========================================
  guardian_secret =
    System.get_env("GUARDIAN_SECRET_KEY") ||
      raise """
      environment variable GUARDIAN_SECRET_KEY is missing.
      You can generate one by calling: mix guardian.gen.secret
      """

  config :insurledger, InsurLedger.Accounts.Guardian, secret_key: guardian_secret

  # ===========================================
  # QR CODE - Signing Secret
  # ===========================================
  qr_signing_secret =
    System.get_env("QR_SIGNING_SECRET") ||
      raise """
      environment variable QR_SIGNING_SECRET is missing.
      You can generate one by calling: mix phx.gen.secret 64
      """

  # Build QR payment URL from PHX_HOST or explicit QR_PAYMENT_URL
  qr_payment_url =
    System.get_env("QR_PAYMENT_URL") ||
      "https://#{host}/pay"

  config :insurledger, InsurLedger.QR,
    signing_secret: qr_signing_secret,
    expiry_seconds: String.to_integer(System.get_env("QR_EXPIRY_SECONDS") || "300")

  config :insurledger, qr_payment_url: qr_payment_url

  # P2P QR signing secret (separate from main QR module for isolation)
  p2p_qr_signing_secret =
    System.get_env("P2P_QR_SIGNING_SECRET") ||
      raise """
      environment variable P2P_QR_SIGNING_SECRET is missing.
      You can generate one by calling: mix phx.gen.secret 64
      """

  config :insurledger, p2p_qr_signing_secret: p2p_qr_signing_secret

  # ===========================================
  # WEBHOOKS - Merchant Integration
  # ===========================================
  config :insurledger, InsurLedger.Webhooks,
    signing_secret: System.get_env("WEBHOOK_SIGNING_SECRET"),
    timeout_ms: String.to_integer(System.get_env("WEBHOOK_TIMEOUT_MS") || "5000"),
    max_retries: String.to_integer(System.get_env("WEBHOOK_MAX_RETRIES") || "5")

  # ===========================================
  # RISK & LIMITS - Production Overrides
  # ===========================================
  # These can be overridden via environment for different deployment tiers
  config :insurledger, :risk,
    max_transaction_amount:
      String.to_integer(System.get_env("MAX_TRANSACTION_AMOUNT") || "1000000"),
    max_daily_amount: String.to_integer(System.get_env("MAX_DAILY_AMOUNT") || "5000000"),
    max_daily_transactions: String.to_integer(System.get_env("MAX_DAILY_TRANSACTIONS") || "50"),
    device_trust_threshold:
      String.to_integer(System.get_env("DEVICE_TRUST_THRESHOLD") || "50000"),
    pin_lockout_attempts: String.to_integer(System.get_env("PIN_LOCKOUT_ATTEMPTS") || "5"),
    pin_lockout_duration: String.to_integer(System.get_env("PIN_LOCKOUT_DURATION") || "1800")

  # ===========================================
  # OBAN - Production Queue Configuration
  # ===========================================
  config :insurledger, Oban,
    repo: InsurLedger.Repo,
    queues: [
      default: String.to_integer(System.get_env("OBAN_DEFAULT_CONCURRENCY") || "10"),
      webhooks: String.to_integer(System.get_env("OBAN_WEBHOOK_CONCURRENCY") || "5"),
      commissions: String.to_integer(System.get_env("OBAN_COMMISSIONS_CONCURRENCY") || "5"),
      reconciliation: String.to_integer(System.get_env("OBAN_RECONCILIATION_CONCURRENCY") || "2"),
      notifications: 20,
      critical: 3
    ]

  # ===========================================
  # SMS PROVIDERS - OTP Delivery (Ghana)
  # ===========================================
  # Primary: Hubtel (Ghana-focused)
  if System.get_env("HUBTEL_CLIENT_ID") do
    config :insurledger, InsurLedger.SMS.Hubtel,
      client_id: System.get_env("HUBTEL_CLIENT_ID"),
      client_secret: System.get_env("HUBTEL_CLIENT_SECRET"),
      sender_id: System.get_env("HUBTEL_SENDER_ID") || "InsurLedger"
  end

  # Alternative: Africa's Talking
  if System.get_env("AT_API_KEY") do
    config :insurledger, InsurLedger.SMS.AfricasTalking,
      api_key: System.get_env("AT_API_KEY"),
      username: System.get_env("AT_USERNAME"),
      sender_id: System.get_env("AT_SENDER_ID")
  end

  # ===========================================
  # MOBILE MONEY PROVIDERS (Future)
  # ===========================================
  # MTN MoMo
  if System.get_env("MTN_MOMO_API_KEY") do
    config :insurledger, InsurLedger.PaymentRails.MtnMomo,
      api_key: System.get_env("MTN_MOMO_API_KEY"),
      api_user: System.get_env("MTN_MOMO_API_USER"),
      api_secret: System.get_env("MTN_MOMO_API_SECRET"),
      subscription_key: System.get_env("MTN_MOMO_SUBSCRIPTION_KEY"),
      environment: System.get_env("MTN_MOMO_ENVIRONMENT") || "sandbox"
  end

  # ===========================================
  # MONITORING - Error Tracking
  # ===========================================
  if dsn = System.get_env("SENTRY_DSN") do
    config :sentry,
      dsn: dsn,
      environment_name: :prod,
      enable_source_code_context: true,
      root_source_code_path: File.cwd!()
  end

  # ===========================================
  # PRODUCTION LOGGING - Structured JSON Logs
  # ===========================================
  log_level =
    case System.get_env("LOG_LEVEL", "info") do
      "debug" -> :debug
      "info" -> :info
      "warning" -> :warning
      "warn" -> :warning
      "error" -> :error
      _ -> :info
    end

  config :logger,
    level: log_level,
    backends: [:console]

  config :logger, :console,
    format: "$time $metadata[$level] $message\n",
    metadata: [:request_id, :user_id, :merchant_id, :transaction_id, :span_id, :trace_id]

  # ===========================================
  # TELEMETRY - Application Metrics
  # ===========================================
  # Enable Prometheus metrics export if configured
  if System.get_env("PROMETHEUS_ENABLED") == "true" do
    config :insurledger, :prometheus_enabled, true
  end

  # ===========================================
  # RATE LIMITING - API Protection
  # ===========================================
  config :insurledger, :rate_limiting,
    # Requests per minute for API endpoints
    api_rpm: String.to_integer(System.get_env("API_RATE_LIMIT_RPM") || "60"),
    # Requests per minute for auth endpoints (stricter)
    auth_rpm: String.to_integer(System.get_env("AUTH_RATE_LIMIT_RPM") || "10"),
    # Requests per minute for payment endpoints
    payment_rpm: String.to_integer(System.get_env("PAYMENT_RATE_LIMIT_RPM") || "30")

  # ===========================================
  # FEATURE FLAGS - Gradual Rollout
  # ===========================================
  config :insurledger, :features,
    # Enable P2P transfers (can be disabled for maintenance)
    p2p_enabled: System.get_env("FEATURE_P2P_ENABLED", "true") == "true",
    # Enable webhook delivery
    webhooks_enabled: System.get_env("FEATURE_WEBHOOKS_ENABLED", "true") == "true",
    # Enable new transaction flow (for A/B testing)
    new_transaction_flow: System.get_env("FEATURE_NEW_TRANSACTION_FLOW", "false") == "true"
end
