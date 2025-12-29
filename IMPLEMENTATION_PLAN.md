# Shika Payments Platform - Implementation Plan

## Overview
Build a UPI-like "Scan → Pay → Instant Receipt" payments platform for Ghana on the existing Phoenix 1.8.3 project.

**Currency:** Ghana Cedi (GHS) - All amounts stored in pesewas (1 GHS = 100 pesewas)

**Current State**: Phoenix project with LiveView, PostgreSQL, Tailwind - no business logic yet.
**Target State**: Full V1 MVP with real-time payments, double-entry ledger, QR codes, and merchant console.

---

## Step 0: Bootstrap Enhancements + CI

### 0.1 Add Required Dependencies to `mix.exs`
```elixir
# Add to deps:
{:oban, "~> 2.17"},           # Background jobs (Postgres-backed)
{:bcrypt_elixir, "~> 3.1"},   # Password/PIN hashing
{:guardian, "~> 2.3"},        # JWT auth for API
{:ex_machina, "~> 2.8", only: :test},  # Test factories
{:mox, "~> 1.1", only: :test},  # Mocking
{:credo, "~> 1.7", only: [:dev, :test]},  # Linting
{:dialyxir, "~> 1.4", only: [:dev, :test]},  # Type checking
{:sobelow, "~> 0.13", only: [:dev, :test]},  # Security scanning
{:excoveralls, "~> 0.18", only: :test},  # Coverage
{:qr_code, "~> 3.1"},         # QR generation
{:timex, "~> 3.7"},           # DateTime utilities
{:money, "~> 1.13"},          # Money handling
```

### 0.2 Create CI Pipeline `.github/workflows/ci.yml`
- Format check
- Credo lint
- Dialyzer type check
- Sobelow security scan
- Test with coverage

### 0.3 Environment Configuration
- Add to `config/config.exs`: Oban config, Guardian config
- Add to `config/runtime.exs`: QR signing secret, rate limit config
- Create `.env.example` for required env vars

### 0.4 Create Documentation Structure
```
docs/
├── ARCHITECTURE.md
├── API.md
├── LEDGER.md
├── SECURITY.md
└── ROADMAP.md
```

**Acceptance**: `mix deps.get && mix compile && mix test` passes

---

## Step 1: Ledger Context

### 1.1 Database Migrations
```
priv/repo/migrations/
├── 001_create_ledger_accounts.exs     # Chart of accounts
├── 002_create_ledger_wallets.exs      # User/merchant wallets
└── 003_create_ledger_entries.exs      # Double-entry journal
```

**Schema: `ledger_accounts`**
- `id` (uuid, PK)
- `code` (string, unique) - e.g., "ASSET:WALLET", "LIABILITY:MERCHANT_PAYABLE"
- `name` (string)
- `type` (enum: asset, liability, equity, revenue, expense)
- `normal_balance` (enum: debit, credit)
- `is_system` (boolean) - protected from deletion
- `timestamps`

**Schema: `ledger_wallets`**
- `id` (uuid, PK)
- `owner_type` (string) - "User" | "Merchant"
- `owner_id` (uuid)
- `ledger_account_id` (uuid, FK)
- `currency` (string, default: "GHS")
- `balance` (integer, pesewas) - cached, derived from entries
- `available_balance` (integer) - balance minus holds
- `status` (enum: active, frozen, closed)
- `timestamps`

**Schema: `ledger_entries`**
- `id` (uuid, PK)
- `transaction_id` (uuid) - groups related entries
- `wallet_id` (uuid, FK, nullable) - for wallet entries
- `ledger_account_id` (uuid, FK) - for system account entries
- `entry_type` (enum: debit, credit)
- `amount` (integer, positive, pesewas)
- `balance_after` (integer) - running balance
- `reference_type` (string) - "Payment", "Refund", "TopUp"
- `reference_id` (uuid)
- `description` (string)
- `metadata` (jsonb)
- `posted_at` (utc_datetime)
- `timestamps` (insert only - immutable)

**Indexes**:
- `ledger_entries` on `(wallet_id, posted_at DESC)`
- `ledger_entries` on `(transaction_id)`
- `ledger_entries` on `(reference_type, reference_id)`
- `ledger_wallets` on `(owner_type, owner_id)`

### 1.2 Context Module: `Shika.Ledger`

**Functions**:
```elixir
# Core operations
Ledger.post_transaction!(entries, opts)  # Atomic multi-entry posting
Ledger.get_balance(wallet_id)            # Current balance
Ledger.get_entries(wallet_id, opts)      # Paginated history
Ledger.recalculate_balance!(wallet_id)   # Reconciliation

# Wallet operations
Ledger.create_wallet(owner, attrs)
Ledger.freeze_wallet(wallet_id, reason)
Ledger.get_wallet_by_owner(owner_type, owner_id)

# Transfer helpers
Ledger.transfer!(from_wallet, to_wallet, amount, reference, opts)
Ledger.credit!(wallet_id, amount, reference, opts)
Ledger.debit!(wallet_id, amount, reference, opts)
```

**Key Invariants**:
- Sum of debits = Sum of credits for any transaction
- Entries are append-only (no updates/deletes)
- Balance never negative unless explicitly allowed
- All amounts in smallest currency unit (pesewas)

### 1.3 Tests
- `test/shika/ledger_test.exs` - Unit tests for all functions
- `test/shika/ledger/entry_test.exs` - Entry validation
- `test/shika/ledger/transfer_test.exs` - Transfer atomicity

**Acceptance**:
- Can create wallets
- Can post balanced transactions
- Unbalanced transactions rejected
- Balance correctly derived from entries

---

## Step 2: Accounts Context

### 2.1 Database Migrations
```
priv/repo/migrations/
├── 004_create_users.exs
├── 005_create_devices.exs
├── 006_create_credentials.exs
└── 007_create_audit_logs.exs
```

**Schema: `users`**
- `id` (uuid, PK)
- `phone` (string, unique, indexed) - Ghana format: +233XXXXXXXXX
- `email` (string, unique, indexed, nullable)
- `full_name` (string)
- `status` (enum: pending_verification, active, suspended, closed)
- `kyc_level` (integer, default: 0) - 0=none, 1=basic, 2=full
- `kyc_verified_at` (utc_datetime, nullable)
- `wallet_id` (uuid, FK, nullable) - linked after creation
- `metadata` (jsonb)
- `timestamps`

**Schema: `devices`**
- `id` (uuid, PK)
- `user_id` (uuid, FK)
- `device_id` (string) - client-provided identifier
- `device_name` (string)
- `platform` (enum: ios, android, web)
- `push_token` (string, nullable)
- `is_trusted` (boolean, default: false)
- `last_seen_at` (utc_datetime)
- `last_ip` (string)
- `status` (enum: active, revoked)
- `timestamps`

**Schema: `credentials`**
- `id` (uuid, PK)
- `user_id` (uuid, FK)
- `type` (enum: pin, password, biometric_token)
- `secret_hash` (string) - bcrypt hash
- `failed_attempts` (integer, default: 0)
- `locked_until` (utc_datetime, nullable)
- `last_used_at` (utc_datetime, nullable)
- `timestamps`

**Schema: `audit_logs`**
- `id` (uuid, PK)
- `actor_type` (string) - "User", "Merchant", "System", "Admin"
- `actor_id` (uuid, nullable)
- `action` (string) - "user.created", "pin.set", "payment.initiated"
- `resource_type` (string, nullable)
- `resource_id` (uuid, nullable)
- `changes` (jsonb) - before/after for updates
- `metadata` (jsonb) - IP, device, request_id
- `ip_address` (string)
- `user_agent` (string)
- `inserted_at` (utc_datetime)

### 2.2 Context Module: `Shika.Accounts`

**Functions**:
```elixir
# User lifecycle
Accounts.register_user(attrs)
Accounts.get_user!(id)
Accounts.get_user_by_phone(phone)
Accounts.update_user(user, attrs)
Accounts.suspend_user(user, reason)

# Device management
Accounts.register_device(user, device_attrs)
Accounts.trust_device(device_id)
Accounts.revoke_device(device_id)
Accounts.get_active_devices(user_id)

# Credentials
Accounts.set_pin(user, pin)
Accounts.verify_pin(user, pin)
Accounts.reset_pin(user, new_pin)
Accounts.lock_credentials(user, type, duration)

# Audit
Accounts.log_action(actor, action, resource, metadata)
Accounts.get_audit_trail(resource, opts)
```

### 2.3 Guardian + API Auth
- `lib/shika/accounts/guardian.ex` - JWT resource encoder
- `lib/shika_web/plugs/auth_pipeline.ex` - API auth plug
- Device token flow: phone verification → device registration → JWT issuance

### 2.4 Tests
- User registration and lifecycle
- Device binding
- PIN set/verify/lockout
- Audit log creation

**Acceptance**:
- Can register user with phone (+233 format)
- Can set and verify PIN
- PIN locked after 5 failed attempts
- Device registration and trust flow works

---

## Step 3: Merchants Context

### 3.1 Database Migrations
```
priv/repo/migrations/
├── 008_create_merchants.exs
├── 009_create_locations.exs
├── 010_create_terminals.exs
└── 011_create_merchant_staff.exs
```

**Schema: `merchants`**
- `id` (uuid, PK)
- `name` (string)
- `display_name` (string)
- `category_code` (string) - MCC code
- `status` (enum: pending, active, suspended)
- `wallet_id` (uuid, FK)
- `settlement_account` (jsonb, nullable) - bank details for V2
- `webhook_url` (string, nullable)
- `webhook_secret` (string, nullable)
- `metadata` (jsonb)
- `timestamps`

**Schema: `locations`**
- `id` (uuid, PK)
- `merchant_id` (uuid, FK)
- `name` (string) - "Main Store", "Downtown Branch"
- `address` (jsonb) - includes GPS coordinates for Ghana
- `is_active` (boolean)
- `timestamps`

**Schema: `terminals`**
- `id` (uuid, PK)
- `location_id` (uuid, FK)
- `merchant_id` (uuid, FK) - denormalized for fast lookup
- `terminal_code` (string, unique) - short code like "T001"
- `name` (string)
- `is_active` (boolean)
- `static_qr_data` (string) - pre-computed static QR payload
- `timestamps`

**Schema: `merchant_staff`**
- `id` (uuid, PK)
- `merchant_id` (uuid, FK)
- `user_id` (uuid, FK, nullable) - linked user account
- `email` (string, unique)
- `password_hash` (string)
- `role` (enum: owner, admin, cashier)
- `permissions` (array of strings)
- `status` (enum: active, suspended)
- `last_login_at` (utc_datetime)
- `timestamps`

### 3.2 Context Module: `Shika.Merchants`

**Functions**:
```elixir
# Merchant lifecycle
Merchants.create_merchant(attrs)
Merchants.get_merchant!(id)
Merchants.update_merchant(merchant, attrs)
Merchants.activate_merchant(merchant)

# Locations & Terminals
Merchants.create_location(merchant, attrs)
Merchants.create_terminal(location, attrs)
Merchants.get_terminal!(id)
Merchants.get_terminal_by_code(code)
Merchants.list_terminals(merchant)

# Staff
Merchants.create_staff(merchant, attrs)
Merchants.authenticate_staff(email, password)
Merchants.update_staff_role(staff, role)

# Webhook config
Merchants.set_webhook(merchant, url)
Merchants.get_webhook_config(merchant)
```

### 3.3 Tests
- Merchant onboarding flow
- Location/terminal hierarchy
- Staff authentication

**Acceptance**:
- Can create merchant with wallet
- Can create locations and terminals
- Terminal gets unique code
- Staff can authenticate

---

## Step 4: QR Context

### 4.1 QR Module: `Shika.QR`

**Static QR Payload** (plaintext, URL-safe base64):
```json
{"t":"TERM001","v":1}
```
- `t`: terminal_code
- `v`: version

**Dynamic QR Payload** (signed):
```json
{
  "t": "TERM001",
  "a": 5000,        // amount in pesewas (GHS 50.00)
  "c": "GHS",
  "r": "INV-123",   // reference
  "x": 1735084800,  // expires_at (unix timestamp)
  "n": "abc123",    // nonce
  "v": 1
}
```
Signature: `HMAC-SHA256(payload, secret)` appended as `.{signature}`

### 4.2 Functions
```elixir
QR.generate_static(terminal)
QR.generate_dynamic(terminal, amount, reference, opts \\ [])
QR.parse(qr_data)              # Returns {:ok, parsed} | {:error, reason}
QR.validate(parsed)            # Checks signature, expiry
QR.decode_payload(qr_string)   # Base64 decode + JSON parse
QR.sign_payload(payload)       # HMAC signing
QR.verify_signature(payload, signature)
```

### 4.3 QR Image Generation
- Use `qr_code` library to generate PNG/SVG
- API endpoint: `GET /api/v1/terminals/:id/qr?type=static|dynamic&amount=X&ref=Y`
- LiveView component for merchant console

### 4.4 Tests
- Static QR generation/parsing
- Dynamic QR with signature validation
- Expired QR rejection
- Tampered payload rejection

**Acceptance**:
- Can generate static QR for terminal
- Can generate dynamic QR with amount
- QR parses correctly
- Signature verification works
- Expired QR rejected

---

## Step 5: Payments Context

### 5.1 Database Migrations
```
priv/repo/migrations/
├── 012_create_payment_intents.exs
├── 013_create_payments.exs
├── 014_create_refunds.exs
└── 015_create_idempotency_keys.exs
```

**Schema: `payment_intents`**
- `id` (uuid, PK)
- `idempotency_key` (string, unique)
- `user_id` (uuid, FK)
- `merchant_id` (uuid, FK)
- `terminal_id` (uuid, FK)
- `amount` (integer, pesewas)
- `currency` (string) - "GHS"
- `reference` (string, nullable) - from QR
- `status` (enum: initiated, authorized, committed, failed, expired, canceled)
- `failure_reason` (string, nullable)
- `risk_score` (integer, nullable)
- `risk_flags` (array of strings)
- `device_id` (uuid, FK, nullable)
- `metadata` (jsonb)
- `expires_at` (utc_datetime)
- `authorized_at` (utc_datetime, nullable)
- `committed_at` (utc_datetime, nullable)
- `timestamps`

**Schema: `payments`**
- `id` (uuid, PK)
- `payment_intent_id` (uuid, FK, unique)
- `transaction_id` (uuid) - ledger transaction
- `user_id` (uuid, FK)
- `merchant_id` (uuid, FK)
- `amount` (integer, pesewas)
- `currency` (string) - "GHS"
- `status` (enum: posted, refunded, partially_refunded, disputed)
- `refunded_amount` (integer, default: 0)
- `receipt_number` (string, unique)
- `timestamps`

**Schema: `refunds`**
- `id` (uuid, PK)
- `payment_id` (uuid, FK)
- `idempotency_key` (string, unique)
- `amount` (integer, pesewas)
- `reason` (string)
- `status` (enum: requested, posted, completed, rejected)
- `transaction_id` (uuid, nullable)
- `requested_by` (uuid) - staff or system
- `timestamps`

**Schema: `idempotency_keys`**
- `key` (string, PK)
- `request_hash` (string) - hash of request params
- `response` (jsonb) - cached response
- `locked_until` (utc_datetime)
- `inserted_at` (utc_datetime)

### 5.2 Context Module: `Shika.Payments`

**State Machine**:
```
PaymentIntent:
  initiated → [authorize] → authorized → [commit] → committed
           ↘ [fail] → failed
           ↘ [expire] → expired
           ↘ [cancel] → canceled
  authorized → [fail] → failed

Payment:
  posted → [refund] → partially_refunded/refunded
        → [dispute] → disputed
```

**Functions**:
```elixir
# Intent lifecycle
Payments.create_intent(user, qr_data, device, idempotency_key)
Payments.authorize_intent(intent, pin)
Payments.commit_intent(intent)  # Creates payment + ledger entries
Payments.cancel_intent(intent, reason)
Payments.expire_stale_intents()  # Background job

# Payment operations
Payments.get_payment!(id)
Payments.get_payment_by_receipt(receipt_number)
Payments.list_user_payments(user_id, opts)
Payments.list_merchant_payments(merchant_id, opts)

# Refunds
Payments.request_refund(payment, amount, reason, actor)
Payments.process_refund(refund)

# Idempotency
Payments.with_idempotency(key, request_hash, fun)
```

### 5.3 Atomic Commit Flow
```elixir
def commit_intent(intent) do
  Repo.transaction(fn ->
    # 1. Lock intent row (SELECT FOR UPDATE)
    # 2. Verify state = :authorized
    # 3. Verify user wallet has sufficient balance
    # 4. Create ledger entries (debit user, credit merchant)
    # 5. Update intent status to :committed
    # 6. Create payment record
    # 7. Publish payment.committed event
  end)
end
```

### 5.4 Event Publishing
- Use Phoenix.PubSub for real-time events
- Topics: `merchant:{merchant_id}`, `user:{user_id}`
- Events: `payment.committed`, `payment.refunded`

### 5.5 Tests
- Intent creation with idempotency
- Full payment flow
- Insufficient balance rejection
- Concurrent payment prevention
- Idempotency key replay

**Acceptance**:
- Payment flow completes end-to-end
- Same idempotency key returns same result
- Ledger balanced after payment
- Events published on commit

---

## Step 6: Merchant LiveView Console

### 6.1 Routes
```elixir
# lib/shika_web/router.ex
scope "/merchant", ShikaWeb.Merchant do
  pipe_through [:browser, :merchant_auth]

  live "/", DashboardLive, :index
  live "/payments", PaymentsLive, :index
  live "/payments/:id", PaymentLive, :show
  live "/terminals", TerminalsLive, :index
  live "/terminals/:id/qr", QRLive, :show
  live "/settings", SettingsLive, :index
end
```

### 6.2 LiveView Components
- `DashboardLive` - Today's stats, recent payments, real-time updates
- `PaymentsLive` - Payment history with filters
- `TerminalsLive` - Terminal management, QR generation
- `QRLive` - Dynamic QR generator with amount input

### 6.3 Real-Time Updates
```elixir
def mount(_params, session, socket) do
  merchant_id = get_merchant_id(session)
  Phoenix.PubSub.subscribe(Shika.PubSub, "merchant:#{merchant_id}")
  # ...
end

def handle_info({:payment_committed, payment}, socket) do
  # Update UI with new payment
  # Show "Paid ✅ GHS XX.XX" toast
end
```

### 6.4 Staff Auth
- Session-based auth for LiveView
- `MerchantAuthPlug` for browser pipeline
- Login page at `/merchant/login`

**Acceptance**:
- Staff can log in
- Dashboard shows real-time payments
- Can generate QR codes
- Payment history displays correctly

---

## Step 7: Customer API

### 7.1 API Routes
```elixir
scope "/api/v1", ShikaWeb.API.V1 do
  pipe_through [:api]

  # Auth (public)
  post "/auth/register", AuthController, :register
  post "/auth/verify", AuthController, :verify
  post "/auth/login", AuthController, :login

  pipe_through [:api_auth]

  # Wallet
  get "/wallet", WalletController, :show
  get "/wallet/transactions", WalletController, :transactions
  post "/wallet/topup", WalletController, :topup  # Mock rail

  # Payments
  post "/payments/scan", PaymentController, :scan      # Parse QR
  post "/payments/initiate", PaymentController, :initiate
  post "/payments/:id/confirm", PaymentController, :confirm
  get "/payments", PaymentController, :index
  get "/payments/:id", PaymentController, :show

  # Profile
  get "/profile", ProfileController, :show
  put "/profile", ProfileController, :update
  post "/profile/pin", ProfileController, :set_pin

  # Devices
  get "/devices", DeviceController, :index
  delete "/devices/:id", DeviceController, :revoke
end
```

### 7.2 Request/Response Format
```json
// POST /api/v1/payments/scan
{
  "qr_data": "eyJ0IjoiVEVSTTAwMSIsInYiOjF9"
}

// Response
{
  "ok": true,
  "data": {
    "merchant_name": "Coffee Shop",
    "terminal_name": "Counter 1",
    "amount": null,        // null for static QR
    "reference": null,
    "type": "static"
  }
}

// POST /api/v1/payments/initiate
{
  "qr_data": "...",
  "amount": 5000,         // GHS 50.00 in pesewas (required for static QR)
  "idempotency_key": "uuid"
}

// POST /api/v1/payments/:id/confirm
{
  "pin": "1234"
}
```

### 7.3 Tests
- Full API integration tests
- Auth flow tests
- Payment flow tests

**Acceptance**:
- Can register and authenticate
- Can scan QR and get merchant info
- Can initiate and confirm payment
- Can view payment history

---

## Step 8: Risk & Limits

### 8.1 Risk Module: `Shika.Risk`

**Limits Configuration** (in config):
```elixir
config :shika, Shika.Risk,
  max_transaction_amount: 1_000_000,   # GHS 10,000 in pesewas
  max_daily_amount: 5_000_000,         # GHS 50,000 in pesewas
  max_daily_transactions: 50,
  pin_lockout_attempts: 5,
  pin_lockout_duration: 30 * 60        # 30 minutes
```

**Functions**:
```elixir
Risk.check_transaction(user, amount, opts)  # Returns :ok | {:error, reason}
Risk.get_daily_usage(user_id, date)
Risk.record_risk_event(user, event_type, metadata)
Risk.is_locked?(user)
```

### 8.2 Audit Logging Enhancement
- All critical actions logged automatically via context callbacks
- Searchable audit trail per user/merchant
- Admin view for suspicious activity

**Acceptance**:
- Payment rejected when exceeding limits
- Daily limits enforced
- Risk events recorded

---

## Step 9: Webhooks with Oban

### 9.1 Oban Configuration
```elixir
config :shika, Oban,
  repo: Shika.Repo,
  plugins: [
    Oban.Plugins.Pruner,
    {Oban.Plugins.Cron, crontab: [
      {"*/5 * * * *", Shika.Workers.ExpireIntentsWorker}
    ]}
  ],
  queues: [default: 10, webhooks: 5, notifications: 20]
```

### 9.2 Webhook Worker
```elixir
defmodule Shika.Workers.WebhookDeliveryWorker do
  use Oban.Worker, queue: :webhooks, max_attempts: 5

  @impl Oban.Worker
  def perform(%{args: %{"merchant_id" => mid, "event" => event, "payload" => payload}}) do
    # 1. Get merchant webhook config
    # 2. Sign payload with webhook secret
    # 3. POST to webhook URL
    # 4. Handle response (retry on 5xx, fail on 4xx)
  end
end
```

### 9.3 Webhook Events
- `payment.committed`
- `payment.refunded`
- `refund.requested`

**Acceptance**:
- Webhooks delivered on payment commit
- Retries on failure
- Signature included in headers

---

## Step 10: Deployment

### 10.1 Production Configuration
- `config/runtime.exs` - All secrets from env vars
- Health endpoint at `/health`
- Release configuration in `mix.exs`

### 10.2 Fly.io Deployment
```toml
# fly.toml
app = "shika-payments"
primary_region = "acc"  # Accra, Ghana

[env]
  PHX_HOST = "shika.fly.dev"
  PORT = "8080"

[http_service]
  internal_port = 8080
  force_https = true

[[services.tcp_checks]]
  grace_period = "30s"
  interval = "15s"
  timeout = "2s"

[deploy]
  release_command = "/app/bin/migrate"
```

### 10.3 Deployment Guide
1. Create Fly app
2. Create Postgres database
3. Set secrets
4. Deploy

**Acceptance**:
- App deploys successfully
- Migrations run on deploy
- Health check passes

---

## Files to Create/Modify

### New Files
```
# Contexts
lib/shika/ledger.ex
lib/shika/ledger/account.ex
lib/shika/ledger/wallet.ex
lib/shika/ledger/entry.ex
lib/shika/accounts.ex
lib/shika/accounts/user.ex
lib/shika/accounts/device.ex
lib/shika/accounts/credential.ex
lib/shika/accounts/audit_log.ex
lib/shika/accounts/guardian.ex
lib/shika/merchants.ex
lib/shika/merchants/merchant.ex
lib/shika/merchants/location.ex
lib/shika/merchants/terminal.ex
lib/shika/merchants/staff.ex
lib/shika/qr.ex
lib/shika/payments.ex
lib/shika/payments/payment_intent.ex
lib/shika/payments/payment.ex
lib/shika/payments/refund.ex
lib/shika/payments/idempotency.ex
lib/shika/risk.ex
lib/shika/webhooks.ex

# Workers
lib/shika/workers/webhook_delivery_worker.ex
lib/shika/workers/expire_intents_worker.ex

# Web - API
lib/shika_web/plugs/api_auth.ex
lib/shika_web/controllers/api/v1/auth_controller.ex
lib/shika_web/controllers/api/v1/wallet_controller.ex
lib/shika_web/controllers/api/v1/payment_controller.ex
lib/shika_web/controllers/api/v1/profile_controller.ex
lib/shika_web/controllers/api/v1/device_controller.ex

# Web - Merchant
lib/shika_web/plugs/merchant_auth.ex
lib/shika_web/live/merchant/dashboard_live.ex
lib/shika_web/live/merchant/payments_live.ex
lib/shika_web/live/merchant/terminals_live.ex
lib/shika_web/live/merchant/qr_live.ex
lib/shika_web/live/merchant/login_live.ex

# Tests
test/shika/ledger_test.exs
test/shika/accounts_test.exs
test/shika/merchants_test.exs
test/shika/qr_test.exs
test/shika/payments_test.exs
test/shika/risk_test.exs
test/shika_web/controllers/api/v1/*_test.exs
test/shika_web/live/merchant/*_test.exs
test/support/factory.ex

# Migrations (15 total)
priv/repo/migrations/

# CI
.github/workflows/ci.yml

# Docs
docs/ARCHITECTURE.md
docs/API.md
docs/LEDGER.md
docs/SECURITY.md
docs/ROADMAP.md

# Deployment
fly.toml
Dockerfile
.env.example
```

### Modified Files
```
mix.exs                     # Add dependencies
config/config.exs           # Add Oban, Guardian config
config/runtime.exs          # Production secrets
lib/shika_web/router.ex     # Add all routes
priv/repo/seeds.exs         # Seed data
```

---

## Execution Order

1. **Step 0**: Dependencies, CI, docs structure
2. **Step 1**: Ledger context (foundation for all money movement)
3. **Step 2**: Accounts context (users, auth)
4. **Step 3**: Merchants context (business setup)
5. **Step 4**: QR context (payment initiation)
6. **Step 5**: Payments context (core flow)
7. **Step 6**: Merchant LiveView (real-time console)
8. **Step 7**: Customer API (mobile app backend)
9. **Step 8**: Risk & limits (safety)
10. **Step 9**: Webhooks (merchant integration)
11. **Step 10**: Deployment (ship it)

Each step will include:
- Migrations
- Schema definitions
- Context functions
- Tests (TDD)
- Documentation updates
