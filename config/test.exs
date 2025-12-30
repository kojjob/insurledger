import Config

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :insurledger, InsurLedger.Repo,
  username: "postgres",
  password: "postgres",
  hostname: "localhost",
  database: "insurledger_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :insurledger, InsurLedgerWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "evmKVNOJF8P1z0jJ9CvwyW6ebcDn7S05lRH/9gWQR0s4HC8XYiByBbpcqf5kIW7c",
  server: false

# In test we don't send emails
config :insurledger, InsurLedger.Mailer, adapter: Swoosh.Adapters.Test

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true

# ===========================================
# OBAN - Test Configuration
# ===========================================
# Use manual testing mode for assert_enqueued and perform_job assertions
# Jobs won't execute automatically - tests explicitly run them
config :insurledger, Oban, testing: :manual

# ===========================================
# P2P - Test Configuration
# ===========================================
# Use a fixed secret for deterministic test results
config :insurledger,
  p2p_qr_signing_secret: "test-p2p-signing-secret-for-deterministic-tests"

# ===========================================
# PAYSTACK - Test Configuration
# ===========================================
# Use fixed test keys for webhook signature verification
config :insurledger, :paystack,
  secret_key: "test_secret_key",
  public_key: "test_public_key",
  base_url: "https://api.paystack.co"

# ===========================================
# SMILE IDENTITY - Test Configuration
# ===========================================
# Use fixed test credentials for KYC verification testing
config :insurledger, :smile_identity,
  partner_id: "test_partner_id",
  api_key: "test_api_key",
  callback_url: "http://localhost:4002/webhooks/smile-identity",
  environment: "sandbox"
