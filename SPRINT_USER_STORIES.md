# Sprint User Stories
# Shika Payments Platform - Ghana

**Project Duration:** 12 Weeks (6 Sprints × 2 Weeks)
**Currency:** Ghana Cedi (GHS) - stored as pesewas (1 GHS = 100 pesewas)

---

## Sprint 1: Foundation (Weeks 1-2)
**Goal:** Project bootstrap, ledger system, and basic user registration

### Epic 1.1: Project Bootstrap
**Points:** 8

#### US-001: Add Project Dependencies
**As a** developer
**I want** all required dependencies installed and configured
**So that** I can start building features

**Acceptance Criteria:**
- [ ] Oban 2.17+ configured for background jobs
- [ ] bcrypt_elixir for password/PIN hashing
- [ ] Guardian for JWT authentication
- [ ] ExCoveralls for test coverage
- [ ] Credo for linting
- [ ] Dialyxir for type checking
- [ ] Sobelow for security scanning
- [ ] qr_code for QR generation
- [ ] All dependencies compile without warnings

**Technical Notes:**
- Configure Oban with PostgreSQL backend
- Set up Guardian with configurable secret

---

#### US-002: Set Up CI Pipeline
**As a** developer
**I want** automated CI checks on every PR
**So that** code quality is maintained

**Acceptance Criteria:**
- [ ] GitHub Actions workflow created
- [ ] Runs `mix format --check-formatted`
- [ ] Runs `mix credo --strict`
- [ ] Runs `mix dialyzer`
- [ ] Runs `mix sobelow`
- [ ] Runs `mix test` with coverage
- [ ] Fails build on any check failure
- [ ] Coverage report uploaded

**Technical Notes:**
- Use PostgreSQL service container
- Cache deps and _build directories

---

### Epic 1.2: Ledger System
**Points:** 21

#### US-003: Create Ledger Accounts Table
**As a** system
**I want** a chart of accounts
**So that** I can categorize all financial entries

**Acceptance Criteria:**
- [ ] Migration creates `ledger_accounts` table
- [ ] Fields: id (UUID), code, name, type, normal_balance, is_system
- [ ] Type enum: asset, liability, equity, revenue, expense
- [ ] Normal balance enum: debit, credit
- [ ] Unique constraint on `code`
- [ ] Seed data creates system accounts

**Schema:**
```elixir
schema "ledger_accounts" do
  field :code, :string
  field :name, :string
  field :type, Ecto.Enum, values: [:asset, :liability, :equity, :revenue, :expense]
  field :normal_balance, Ecto.Enum, values: [:debit, :credit]
  field :is_system, :boolean, default: false
  timestamps()
end
```

---

#### US-004: Create Wallets Table
**As a** system
**I want** to create wallets for users and merchants
**So that** they can hold GHS balances

**Acceptance Criteria:**
- [ ] Migration creates `ledger_wallets` table
- [ ] Fields: id, owner_type, owner_id, ledger_account_id, currency, balance, available_balance, status
- [ ] Currency defaults to "GHS"
- [ ] Balance stored in pesewas (integer)
- [ ] Status enum: active, frozen, closed
- [ ] Index on (owner_type, owner_id)

**Technical Notes:**
- Balance is cached, derived from ledger entries
- Available balance = balance - holds

---

#### US-005: Create Ledger Entries Table
**As a** system
**I want** immutable ledger entries
**So that** all financial transactions are auditable

**Acceptance Criteria:**
- [ ] Migration creates `ledger_entries` table
- [ ] Fields: id, transaction_id, wallet_id, ledger_account_id, entry_type, amount, balance_after, reference_type, reference_id, description, metadata, posted_at
- [ ] Entry type enum: debit, credit
- [ ] Amount always positive (integer, pesewas)
- [ ] Indexes on: (wallet_id, posted_at DESC), (transaction_id), (reference_type, reference_id)
- [ ] No update/delete operations allowed

**Technical Notes:**
- transaction_id groups related entries
- balance_after calculated at insert time

---

#### US-006: Implement Post Transaction Function
**As a** developer
**I want** to post balanced transactions atomically
**So that** ledger integrity is maintained

**Acceptance Criteria:**
- [ ] `Ledger.post_transaction!(entries, opts)` function created
- [ ] Validates sum of debits = sum of credits
- [ ] Creates all entries in single transaction
- [ ] Updates wallet balances atomically
- [ ] Calculates balance_after for each entry
- [ ] Returns transaction_id on success
- [ ] Raises error on unbalanced transaction

**Test Cases:**
```elixir
test "posts balanced transaction" do
  # Debit user wallet 5000 pesewas, credit merchant wallet 5000 pesewas
end

test "rejects unbalanced transaction" do
  # Debit 5000, credit 4000 -> error
end

test "updates wallet balances" do
  # After post, wallet.balance reflects change
end
```

---

#### US-007: Implement Transfer Function
**As a** developer
**I want** a helper to transfer between wallets
**So that** I can easily move funds

**Acceptance Criteria:**
- [ ] `Ledger.transfer!(from_wallet, to_wallet, amount, reference, opts)` created
- [ ] Creates debit entry for source wallet
- [ ] Creates credit entry for destination wallet
- [ ] Validates sufficient balance
- [ ] Returns {:ok, transaction_id} or raises error
- [ ] Reference links to payment/refund/topup

**Test Cases:**
```elixir
test "transfers funds between wallets" do
  # User with 10000 pesewas transfers 5000 to merchant
  # User balance: 5000, Merchant balance: +5000
end

test "rejects insufficient balance" do
  # User with 1000 tries to transfer 5000 -> error
end
```

---

### Epic 1.3: User Registration
**Points:** 13

#### US-008: Create Users Table
**As a** system
**I want** to store user information
**So that** customers can register

**Acceptance Criteria:**
- [ ] Migration creates `users` table
- [ ] Fields: id (UUID), phone, email, full_name, status, kyc_level, kyc_verified_at, wallet_id, metadata
- [ ] Phone format validated for Ghana (+233)
- [ ] Status enum: pending_verification, active, suspended, closed
- [ ] Unique constraints on phone and email
- [ ] Index on phone

---

#### US-009: Implement User Registration
**As a** customer
**I want** to register with my phone number
**So that** I can use the payment service

**Acceptance Criteria:**
- [ ] `Accounts.register_user(attrs)` function created
- [ ] Validates phone format (+233XXXXXXXXX)
- [ ] Creates user with status: pending_verification
- [ ] Creates associated wallet with 0 balance
- [ ] Returns {:ok, user} or {:error, changeset}

**API Endpoint:**
```
POST /api/v1/auth/register
{
  "phone": "+233241234567",
  "full_name": "Kofi Mensah"
}
```

---

#### US-010: Create Credentials Table
**As a** system
**I want** to securely store user PINs
**So that** transactions are authorized

**Acceptance Criteria:**
- [ ] Migration creates `credentials` table
- [ ] Fields: id, user_id, type, secret_hash, failed_attempts, locked_until, last_used_at
- [ ] Type enum: pin, password, biometric_token
- [ ] secret_hash uses bcrypt
- [ ] Index on (user_id, type)

---

#### US-011: Implement PIN Set/Verify
**As a** customer
**I want** to set and verify my PIN
**So that** I can authorize payments

**Acceptance Criteria:**
- [ ] `Accounts.set_pin(user, pin)` created
- [ ] PIN must be 4-6 digits
- [ ] PIN hashed with bcrypt
- [ ] `Accounts.verify_pin(user, pin)` returns true/false
- [ ] Failed attempts incremented on wrong PIN
- [ ] Account locked after 5 failed attempts
- [ ] Lock duration: 30 minutes

**Test Cases:**
```elixir
test "sets PIN successfully" do
  # User sets PIN "1234", stored as hash
end

test "verifies correct PIN" do
  # verify_pin("1234") returns true
end

test "locks after 5 failures" do
  # 5 wrong PINs -> locked_until set
end
```

---

## Sprint 2: Merchants & Auth (Weeks 3-4)
**Goal:** Merchant onboarding, terminals, and API authentication

### Epic 2.1: Merchant System
**Points:** 21

#### US-012: Create Merchants Table
**As a** system
**I want** to store merchant information
**So that** businesses can accept payments

**Acceptance Criteria:**
- [ ] Migration creates `merchants` table
- [ ] Fields: id, name, display_name, category_code, status, wallet_id, settlement_account, webhook_url, webhook_secret, metadata
- [ ] Status enum: pending, active, suspended
- [ ] Creates associated wallet on creation

---

#### US-013: Create Locations Table
**As a** merchant
**I want** to create multiple business locations
**So that** I can organize my terminals

**Acceptance Criteria:**
- [ ] Migration creates `locations` table
- [ ] Fields: id, merchant_id, name, address (JSONB), is_active
- [ ] Foreign key to merchants
- [ ] Address includes: street, city, region, postal_code, gps_coordinates

---

#### US-014: Create Terminals Table
**As a** merchant
**I want** to create payment terminals
**So that** customers can scan and pay

**Acceptance Criteria:**
- [ ] Migration creates `terminals` table
- [ ] Fields: id, location_id, merchant_id, terminal_code, name, is_active, static_qr_data
- [ ] Terminal code auto-generated (e.g., T001, T002)
- [ ] Unique constraint on terminal_code
- [ ] Static QR data pre-computed on creation

---

#### US-015: Create Merchant Staff Table
**As a** merchant owner
**I want** to add staff members
**So that** they can manage my business

**Acceptance Criteria:**
- [ ] Migration creates `merchant_staff` table
- [ ] Fields: id, merchant_id, user_id, email, password_hash, role, permissions, status, last_login_at
- [ ] Role enum: owner, admin, cashier
- [ ] Permissions: array of strings
- [ ] Unique constraint on email

**Permissions:**
- `payments.view` - View payments
- `payments.refund` - Process refunds
- `terminals.manage` - Create/edit terminals
- `staff.manage` - Manage staff members

---

#### US-016: Implement Merchant Onboarding
**As a** business owner
**I want** to register my merchant account
**So that** I can accept payments

**Acceptance Criteria:**
- [ ] `Merchants.create_merchant(attrs)` function
- [ ] Creates merchant with wallet
- [ ] Creates default location
- [ ] Creates owner staff account
- [ ] Returns {:ok, merchant} or {:error, changeset}

---

#### US-017: Implement Terminal Management
**As a** merchant
**I want** to create and manage terminals
**So that** I can accept payments at different counters

**Acceptance Criteria:**
- [ ] `Merchants.create_terminal(location, attrs)` function
- [ ] Auto-generates unique terminal_code
- [ ] Pre-computes static_qr_data
- [ ] `Merchants.list_terminals(merchant)` returns all terminals
- [ ] `Merchants.get_terminal_by_code(code)` for QR lookup

---

### Epic 2.2: Authentication
**Points:** 13

#### US-018: Implement Guardian JWT
**As a** system
**I want** JWT-based API authentication
**So that** customers can securely access the API

**Acceptance Criteria:**
- [ ] Guardian configured with configurable secret
- [ ] `Accounts.Guardian` module encodes/decodes user
- [ ] Token expiry: 1 hour
- [ ] Refresh token support
- [ ] Token claims include: user_id, device_id

---

#### US-019: Create Devices Table
**As a** system
**I want** to track user devices
**So that** I can manage device trust

**Acceptance Criteria:**
- [ ] Migration creates `devices` table
- [ ] Fields: id, user_id, device_id, device_name, platform, push_token, is_trusted, last_seen_at, last_ip, status
- [ ] Platform enum: ios, android, web
- [ ] Status enum: active, revoked

---

#### US-020: Implement API Auth Flow
**As a** customer
**I want** to authenticate via API
**So that** I can access my wallet

**Acceptance Criteria:**
- [ ] `POST /api/v1/auth/login` endpoint
- [ ] Accepts phone + device_id
- [ ] Returns JWT token + user info
- [ ] `AuthPipeline` plug validates token
- [ ] Protected routes require valid token

**API Endpoints:**
```
POST /api/v1/auth/login
{
  "phone": "+233241234567",
  "device_id": "uuid"
}

Response:
{
  "ok": true,
  "data": {
    "token": "jwt-token",
    "user": { ... }
  }
}
```

---

#### US-021: Implement Merchant Auth
**As a** merchant staff
**I want** to login to the console
**So that** I can manage my business

**Acceptance Criteria:**
- [ ] Session-based authentication for LiveView
- [ ] `MerchantAuthPlug` for browser pipeline
- [ ] Login page at `/merchant/login`
- [ ] Staff can login with email/password
- [ ] Session expires after 24 hours

---

## Sprint 3: QR & Payment Intent (Weeks 5-6)
**Goal:** QR generation/parsing and payment intent creation

### Epic 3.1: QR System
**Points:** 13

#### US-022: Implement Static QR Generation
**As a** merchant
**I want** to generate static QR codes
**So that** customers can scan and pay any amount

**Acceptance Criteria:**
- [ ] `QR.generate_static(terminal)` function
- [ ] Payload: `{"t":"TERM001","v":1}`
- [ ] URL-safe base64 encoded
- [ ] Returns PNG/SVG image data
- [ ] QR stored in terminal.static_qr_data

---

#### US-023: Implement Dynamic QR Generation
**As a** merchant
**I want** to generate QR codes with amount
**So that** customers pay exact amount

**Acceptance Criteria:**
- [ ] `QR.generate_dynamic(terminal, amount, reference, opts)` function
- [ ] Payload includes: terminal, amount (pesewas), currency (GHS), reference, expires_at, nonce
- [ ] HMAC-SHA256 signature appended
- [ ] Default expiry: 5 minutes
- [ ] Returns base64 encoded payload + QR image

**Payload Format:**
```json
{
  "t": "TERM001",
  "a": 5000,
  "c": "GHS",
  "r": "INV-123",
  "x": 1735084800,
  "n": "random-nonce",
  "v": 1
}
```

---

#### US-024: Implement QR Parsing & Validation
**As a** system
**I want** to parse and validate QR payloads
**So that** only valid payments are processed

**Acceptance Criteria:**
- [ ] `QR.parse(qr_data)` decodes base64 + JSON
- [ ] `QR.validate(parsed)` checks signature + expiry
- [ ] Returns {:ok, parsed_data} or {:error, reason}
- [ ] Errors: invalid_signature, expired, invalid_format, unknown_terminal

**Test Cases:**
```elixir
test "parses static QR" do
  # {"t":"TERM001","v":1} -> {:ok, %{terminal: "TERM001", ...}}
end

test "validates dynamic QR signature" do
  # Valid signature -> :ok
end

test "rejects expired QR" do
  # expires_at in past -> {:error, :expired}
end

test "rejects tampered QR" do
  # Modified payload -> {:error, :invalid_signature}
end
```

---

### Epic 3.2: Payment Intent
**Points:** 21

#### US-025: Create Payment Intents Table
**As a** system
**I want** to create payment intents
**So that** payments can be authorized before committing

**Acceptance Criteria:**
- [ ] Migration creates `payment_intents` table
- [ ] Fields: id, idempotency_key, user_id, merchant_id, terminal_id, amount, currency, reference, status, failure_reason, risk_score, risk_flags, device_id, metadata, expires_at, authorized_at, committed_at
- [ ] Status enum: initiated, authorized, committed, failed, expired, canceled
- [ ] Unique constraint on idempotency_key
- [ ] Index on (user_id, created_at DESC)

---

#### US-026: Create Idempotency Keys Table
**As a** system
**I want** to store idempotency keys
**So that** duplicate requests return same response

**Acceptance Criteria:**
- [ ] Migration creates `idempotency_keys` table
- [ ] Fields: key (PK), request_hash, response (JSONB), locked_until, inserted_at
- [ ] Key expires after 24 hours
- [ ] Request hash prevents misuse

---

#### US-027: Implement Payment Intent Creation
**As a** customer
**I want** to initiate a payment
**So that** I can review before confirming

**Acceptance Criteria:**
- [ ] `Payments.create_intent(user, qr_data, device, idempotency_key)` function
- [ ] Validates QR data
- [ ] Checks merchant/terminal active
- [ ] Checks user has sufficient balance
- [ ] Creates intent with status: initiated
- [ ] Intent expires in 5 minutes
- [ ] Returns {:ok, intent} or {:error, reason}

**API Endpoint:**
```
POST /api/v1/payments/initiate
{
  "qr_data": "base64-payload",
  "amount": 5000,  // Required for static QR
  "idempotency_key": "uuid"
}

Response:
{
  "ok": true,
  "data": {
    "intent_id": "uuid",
    "merchant_name": "Coffee Shop",
    "terminal_name": "Counter 1",
    "amount": 5000,
    "currency": "GHS",
    "expires_at": "2024-12-24T10:35:00Z"
  }
}
```

---

#### US-028: Implement QR Scan Endpoint
**As a** customer
**I want** to scan a QR and see merchant details
**So that** I know who I'm paying

**Acceptance Criteria:**
- [ ] `POST /api/v1/payments/scan` endpoint
- [ ] Accepts QR data
- [ ] Returns merchant name, terminal name, amount (if dynamic)
- [ ] Validates QR signature and expiry
- [ ] Returns error for invalid/expired QR

**API Endpoint:**
```
POST /api/v1/payments/scan
{
  "qr_data": "base64-payload"
}

Response:
{
  "ok": true,
  "data": {
    "type": "static",  // or "dynamic"
    "merchant_name": "Coffee Shop",
    "terminal_name": "Counter 1",
    "amount": null,  // or amount in pesewas
    "reference": null
  }
}
```

---

## Sprint 4: Payment Commit & LiveView (Weeks 7-8)
**Goal:** Complete payment flow and merchant real-time console

### Epic 4.1: Payment Commit
**Points:** 21

#### US-029: Create Payments Table
**As a** system
**I want** to store completed payments
**So that** there is a permanent record

**Acceptance Criteria:**
- [ ] Migration creates `payments` table
- [ ] Fields: id, payment_intent_id, transaction_id, user_id, merchant_id, amount, currency, status, refunded_amount, receipt_number
- [ ] Status enum: posted, refunded, partially_refunded, disputed
- [ ] Unique constraint on payment_intent_id
- [ ] Unique constraint on receipt_number
- [ ] receipt_number auto-generated (e.g., RCP-123456)

---

#### US-030: Implement Payment Authorization
**As a** customer
**I want** to authorize payment with PIN
**So that** my payment is secured

**Acceptance Criteria:**
- [ ] `Payments.authorize_intent(intent, pin)` function
- [ ] Validates PIN
- [ ] Updates intent status to: authorized
- [ ] Sets authorized_at timestamp
- [ ] Returns {:ok, intent} or {:error, :invalid_pin}

---

#### US-031: Implement Payment Commit
**As a** system
**I want** to atomically commit payments
**So that** ledger integrity is maintained

**Acceptance Criteria:**
- [ ] `Payments.commit_intent(intent)` function
- [ ] Transaction includes:
  - Lock intent row (SELECT FOR UPDATE)
  - Verify state = authorized
  - Verify sufficient balance
  - Create ledger entries (debit user, credit merchant)
  - Update intent status to: committed
  - Create payment record
  - Publish payment.committed event
- [ ] Returns {:ok, payment} or {:error, reason}

---

#### US-032: Implement Confirm Payment Endpoint
**As a** customer
**I want** to confirm payment with PIN
**So that** the payment is completed

**Acceptance Criteria:**
- [ ] `POST /api/v1/payments/:id/confirm` endpoint
- [ ] Accepts PIN
- [ ] Calls authorize_intent + commit_intent
- [ ] Returns payment receipt on success
- [ ] Idempotent (same request returns same result)

**API Endpoint:**
```
POST /api/v1/payments/:id/confirm
{
  "pin": "1234"
}

Response:
{
  "ok": true,
  "data": {
    "payment_id": "uuid",
    "receipt_number": "RCP-123456",
    "amount": 5000,
    "currency": "GHS",
    "merchant_name": "Coffee Shop",
    "created_at": "2024-12-24T10:30:00Z"
  }
}
```

---

### Epic 4.2: Real-Time Events
**Points:** 8

#### US-033: Implement PubSub Events
**As a** system
**I want** to publish payment events
**So that** merchants receive real-time updates

**Acceptance Criteria:**
- [ ] Phoenix.PubSub configured
- [ ] Topics: `merchant:{merchant_id}`, `user:{user_id}`
- [ ] Events: `payment.committed`, `payment.refunded`
- [ ] Event payload includes: payment_id, amount, receipt_number, user reference

---

### Epic 4.3: Merchant LiveView
**Points:** 21

#### US-034: Create Merchant Dashboard LiveView
**As a** merchant
**I want** a real-time dashboard
**So that** I see payments instantly

**Acceptance Criteria:**
- [ ] `/merchant` route renders DashboardLive
- [ ] Subscribes to `merchant:{id}` topic
- [ ] Shows today's stats: total received, transaction count, average
- [ ] Shows recent payments list (last 10)
- [ ] Updates in real-time when payment received
- [ ] Shows "Paid ✓ GHS XX.XX" toast notification

---

#### US-035: Create Terminals LiveView
**As a** merchant
**I want** to manage my terminals
**So that** I can generate QR codes

**Acceptance Criteria:**
- [ ] `/merchant/terminals` route renders TerminalsLive
- [ ] Lists all terminals with status
- [ ] Can create new terminal
- [ ] Can view terminal QR code
- [ ] Can deactivate terminal

---

#### US-036: Create QR Generator LiveView
**As a** merchant
**I want** to generate QR codes with amounts
**So that** customers pay exact amount

**Acceptance Criteria:**
- [ ] `/merchant/terminals/:id/qr` route renders QRLive
- [ ] Can generate static QR (download PNG/SVG)
- [ ] Can enter amount for dynamic QR
- [ ] Dynamic QR shows countdown timer
- [ ] Full-screen mode for customer scanning

---

#### US-037: Create Payments History LiveView
**As a** merchant
**I want** to view payment history
**So that** I can track my revenue

**Acceptance Criteria:**
- [ ] `/merchant/payments` route renders PaymentsLive
- [ ] Paginated list of all payments
- [ ] Filters: date range, terminal, amount range
- [ ] Search by receipt number
- [ ] Export to CSV

---

## Sprint 5: Refunds & Risk (Weeks 9-10)
**Goal:** Refund processing and risk management

### Epic 5.1: Refunds
**Points:** 13

#### US-038: Create Refunds Table
**As a** system
**I want** to track refunds
**So that** there is an audit trail

**Acceptance Criteria:**
- [ ] Migration creates `refunds` table
- [ ] Fields: id, payment_id, idempotency_key, amount, reason, status, transaction_id, requested_by
- [ ] Status enum: requested, posted, completed, rejected
- [ ] Unique constraint on idempotency_key

---

#### US-039: Implement Refund Processing
**As a** merchant
**I want** to refund payments
**So that** I can handle customer complaints

**Acceptance Criteria:**
- [ ] `Payments.request_refund(payment, amount, reason, actor)` function
- [ ] Validates amount <= (payment.amount - payment.refunded_amount)
- [ ] Creates refund record with status: requested
- [ ] `Payments.process_refund(refund)` function
- [ ] Creates ledger entries (debit merchant, credit user)
- [ ] Updates payment.refunded_amount
- [ ] Updates payment.status if fully refunded
- [ ] Returns {:ok, refund} or {:error, reason}

---

#### US-040: Add Refund UI to Merchant Console
**As a** merchant
**I want** to refund from the console
**So that** I can quickly process refunds

**Acceptance Criteria:**
- [ ] Payment detail shows refund button
- [ ] Refund modal with amount and reason inputs
- [ ] Partial refund supported
- [ ] Confirmation before processing
- [ ] Success/error feedback

---

### Epic 5.2: Risk Management
**Points:** 13

#### US-041: Implement Transaction Limits
**As a** system
**I want** to enforce transaction limits
**So that** fraud is prevented

**Acceptance Criteria:**
- [ ] `Risk.check_transaction(user, amount, opts)` function
- [ ] Checks: max_transaction_amount, max_daily_amount, max_daily_transactions
- [ ] Default limits in config
- [ ] Returns :ok or {:error, :limit_exceeded, reason}

**Limits Configuration:**
```elixir
config :shika, Shika.Risk,
  max_transaction_amount: 1_000_000,  # GHS 10,000 in pesewas
  max_daily_amount: 5_000_000,        # GHS 50,000 in pesewas
  max_daily_transactions: 50
```

---

#### US-042: Create Audit Logs Table
**As a** system
**I want** comprehensive audit logs
**So that** all actions are traceable

**Acceptance Criteria:**
- [ ] Migration creates `audit_logs` table
- [ ] Fields: id, actor_type, actor_id, action, resource_type, resource_id, changes, metadata, ip_address, user_agent, inserted_at
- [ ] All critical actions logged automatically
- [ ] Searchable by actor, action, resource

---

#### US-043: Implement Audit Logging
**As a** system
**I want** automatic audit logging
**So that** I don't miss any actions

**Acceptance Criteria:**
- [ ] `Accounts.log_action(actor, action, resource, metadata)` function
- [ ] Integrated into context callbacks
- [ ] Actions logged: user.created, pin.set, pin.changed, payment.initiated, payment.committed, refund.processed
- [ ] Metadata includes IP, device, request_id

---

## Sprint 6: Webhooks & Deployment (Weeks 11-12)
**Goal:** Webhook delivery, production hardening, and deployment

### Epic 6.1: Webhooks
**Points:** 13

#### US-044: Configure Oban Jobs
**As a** system
**I want** background job processing
**So that** webhooks are delivered reliably

**Acceptance Criteria:**
- [ ] Oban configured in config.exs
- [ ] Queues: default (10), webhooks (5), notifications (20)
- [ ] Pruner plugin configured
- [ ] Cron job for expiring stale intents

---

#### US-045: Implement Webhook Delivery Worker
**As a** system
**I want** to deliver webhooks to merchants
**So that** they can integrate with their systems

**Acceptance Criteria:**
- [ ] `WebhookDeliveryWorker` Oban worker created
- [ ] Signs payload with merchant webhook_secret
- [ ] POSTs to merchant webhook_url
- [ ] Retries on 5xx errors (max 5 attempts)
- [ ] Fails on 4xx errors
- [ ] Includes X-Shika-Signature header

**Webhook Payload:**
```json
{
  "event": "payment.committed",
  "timestamp": "2024-12-24T10:30:00Z",
  "data": {
    "payment_id": "uuid",
    "amount": 5000,
    "currency": "GHS",
    "receipt_number": "RCP-123456"
  }
}
```

---

#### US-046: Add Webhook Configuration to Merchant Console
**As a** merchant
**I want** to configure webhooks
**So that** I receive payment notifications

**Acceptance Criteria:**
- [ ] Settings page shows webhook configuration
- [ ] Can set webhook URL
- [ ] Can regenerate webhook secret
- [ ] Test webhook button sends test payload
- [ ] Shows recent webhook deliveries with status

---

### Epic 6.2: Production Hardening
**Points:** 13

#### US-047: Implement Health Check Endpoint
**As an** operator
**I want** a health check endpoint
**So that** I can monitor the application

**Acceptance Criteria:**
- [ ] `GET /health` endpoint
- [ ] Returns 200 OK when healthy
- [ ] Checks: database connectivity, cache, job queue
- [ ] Returns 503 if any check fails
- [ ] No authentication required

---

#### US-048: Configure Production Environment
**As a** developer
**I want** production-ready configuration
**So that** the app runs securely

**Acceptance Criteria:**
- [ ] All secrets from environment variables
- [ ] Force SSL in production
- [ ] Proper CORS configuration
- [ ] Rate limiting configured
- [ ] Error tracking integration (optional)

---

#### US-049: Create Deployment Configuration
**As a** developer
**I want** deployment automation
**So that** I can ship quickly

**Acceptance Criteria:**
- [ ] Dockerfile created
- [ ] fly.toml for Fly.io deployment
- [ ] Release configuration in mix.exs
- [ ] Migration runs on deploy
- [ ] .env.example with all required variables

---

#### US-050: Write Deployment Documentation
**As a** developer
**I want** deployment documentation
**So that** anyone can deploy

**Acceptance Criteria:**
- [ ] docs/DEPLOYMENT.md created
- [ ] Fly.io deployment steps
- [ ] Docker deployment steps
- [ ] Environment variable reference
- [ ] Troubleshooting guide

---

## Story Point Summary

| Sprint | Points | Focus |
|--------|--------|-------|
| Sprint 1 | 42 | Foundation, Ledger, Users |
| Sprint 2 | 34 | Merchants, Auth |
| Sprint 3 | 34 | QR, Payment Intent |
| Sprint 4 | 50 | Payment Commit, LiveView |
| Sprint 5 | 26 | Refunds, Risk |
| Sprint 6 | 26 | Webhooks, Deployment |
| **Total** | **212** | |

---

## Definition of Done

- [ ] Code compiles without warnings
- [ ] All tests pass (minimum 90% coverage)
- [ ] Credo lint passes
- [ ] Code reviewed and approved
- [ ] Documentation updated
- [ ] Acceptance criteria met
- [ ] Feature merged to main

---

## Backlog (Future Sprints)

### V2 Features
- Bank settlement integration
- P2P payments
- Recurring payments
- Multi-currency support
- Advanced fraud detection
- Mobile app (React Native/Flutter)
- Merchant analytics dashboard
- Admin panel
