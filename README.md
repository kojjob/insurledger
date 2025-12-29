# InsurLedger Payments Platform

> **"InsurLedger"** - Swahili for "Hold" or "Catch" - A real-time QR payments platform for Ghana

[![CI](https://github.com/your-org/insurledger/actions/workflows/ci.yml/badge.svg)](https://github.com/your-org/insurledger/actions)
[![Coverage](https://img.shields.io/badge/coverage-90%25-brightgreen.svg)](https://github.com/your-org/insurledger)
[![License](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

## Overview

InsurLedger is a UPI-inspired mobile payments platform built for Ghana's growing digital economy. It enables instant QR-based payments between customers and merchants with real-time confirmation, double-entry ledger integrity, and comprehensive audit trails.

### Key Features

- **Instant QR Payments** - Scan → Pay → Receive confirmation in under 2 seconds
- **Real-Time Merchant Console** - LiveView-powered dashboard with instant "Paid ✓" notifications
- **Double-Entry Ledger** - Append-only, audit-safe financial records
- **Closed-Loop Wallet** - GHS wallet system with full transaction history
- **Idempotent Operations** - Safe retry handling, no double-charging
- **Ghana-First Design** - Built for local market with GHS currency support

## Strategic Vision

InsurLedger is evolving from a closed-loop wallet to a **Hybrid Smart Layer** - an intelligent payment orchestration platform that connects to existing Mobile Money infrastructure across West Africa.

### The Pivot: From Wallet to Payment Orchestrator

Instead of holding funds directly, InsurLedger acts as a smart routing layer that:
- **Connects to GhIPSS MMI** for instant domestic Mobile Money interoperability
- **Integrates with PAPSS** for cross-border payments across Africa
- **Maintains a Shadow Ledger** for analytics without fund custody
- **Provides real-time confirmation** via Phoenix Channels

### Regional Expansion Roadmap

| Phase | Market | Timeline | Focus |
|-------|--------|----------|-------|
| 1 | 🇬🇭 Ghana | MVP | GhIPSS MMI integration, merchant adoption |
| 2 | 🇨🇮 Côte d'Ivoire | Year 1 | Francophone expansion via PAPSS |
| 3 | 🇳🇬 Nigeria | Year 2 | Scale & NIBSS integration |
| 4 | 🌍 WAEMU | Year 3+ | Pan-West African coverage |

📄 **[Full Strategy Document →](docs/strategy/WEST_AFRICA_PAYMENT_LAYER.md)**

## Currency

All monetary amounts are stored in **pesewas** (the smallest unit of Ghana Cedi):
- 1 GHS = 100 pesewas
- Example: GHS 50.00 is stored as `5000` pesewas

## Architecture

```
┌─────────────────┐     ┌─────────────────┐
│  Customer App   │     │ Merchant Console│
│   (Mobile API)  │     │   (LiveView)    │
└────────┬────────┘     └────────┬────────┘
         │                       │
         ▼                       ▼
┌─────────────────────────────────────────┐
│           Phoenix Application           │
│  ┌─────────┐ ┌─────────┐ ┌─────────┐   │
│  │ Accounts│ │Merchants│ │Payments │   │
│  └─────────┘ └─────────┘ └─────────┘   │
│  ┌─────────┐ ┌─────────┐ ┌─────────┐   │
│  │ Ledger  │ │   QR    │ │  Risk   │   │
│  └─────────┘ └─────────┘ └─────────┘   │
└────────────────────┬────────────────────┘
                     │
         ┌───────────┴───────────┐
         ▼                       ▼
┌─────────────────┐     ┌─────────────────┐
│   PostgreSQL    │     │  Phoenix PubSub │
│  (Single Store) │     │  (Real-time)    │
└─────────────────┘     └─────────────────┘
```

## Tech Stack

| Component | Technology |
|-----------|------------|
| Backend | Elixir 1.15+ / Phoenix 1.8.3 |
| Real-time | Phoenix LiveView 1.1.0 |
| Database | PostgreSQL 15+ |
| Background Jobs | Oban (Postgres-backed) |
| Authentication | Guardian (JWT) + bcrypt |
| Styling | TailwindCSS 4.x |
| QR Generation | qr_code library |

## Quick Start

### Prerequisites

- Elixir 1.15+
- Erlang/OTP 26+
- PostgreSQL 15+
- Node.js 18+ (for assets)

### Installation

```bash
# Clone the repository
git clone https://github.com/your-org/insurledger.git
cd insurledger

# Install dependencies
mix setup

# Start the server
mix phx.server
```

Visit:
- Customer API: `http://localhost:4000/api/v1`
- Merchant Console: `http://localhost:4000/merchant`

### Environment Variables

Copy `.env.example` to `.env` and configure:

```bash
# Database
DATABASE_URL=postgres://postgres:postgres@localhost/insurledger_dev

# Security
SECRET_KEY_BASE=your-secret-key-base-here
GUARDIAN_SECRET_KEY=your-guardian-secret-here
QR_SIGNING_SECRET=your-qr-signing-secret-here

# Optional
PHX_HOST=localhost
PORT=4000
```

## Project Structure

```
insurledger/
├── lib/
│   ├── insurledger/                    # Core business logic
│   │   ├── accounts/             # User management, auth
│   │   ├── merchants/            # Merchant, locations, terminals
│   │   ├── ledger/               # Double-entry accounting
│   │   ├── payments/             # Payment processing
│   │   ├── qr/                   # QR generation/validation
│   │   ├── risk/                 # Risk checks, limits
│   │   └── workers/              # Background jobs (Oban)
│   │
│   └── insurledger_web/                # Web layer
│       ├── controllers/api/v1/   # Customer API
│       ├── live/merchant/        # Merchant LiveView
│       └── plugs/                # Auth pipelines
│
├── priv/
│   └── repo/migrations/          # Database migrations
│
├── test/                         # Test suite
│   ├── insurledger/                    # Context tests
│   ├── insurledger_web/                # Controller/LiveView tests
│   └── support/                  # Test helpers, factories
│
└── docs/                         # Documentation
    ├── strategy/                 # Strategic planning
    │   └── WEST_AFRICA_PAYMENT_LAYER.md
    ├── ARCHITECTURE.md
    ├── API.md
    ├── LEDGER.md
    └── SECURITY.md
```

## Bounded Contexts

| Context | Responsibility |
|---------|---------------|
| **Ledger** | Double-entry accounting, wallet balances, transaction history |
| **Accounts** | User registration, devices, PIN management, audit logs |
| **Merchants** | Business profiles, locations, terminals, staff |
| **QR** | Static/dynamic QR generation, payload signing, validation |
| **Payments** | Payment intents, commits, refunds, idempotency |
| **Risk** | Transaction limits, fraud detection, velocity checks |

## Payment Flow

```
1. Customer scans merchant QR code
   └─► POST /api/v1/payments/scan
       Returns: merchant info, amount (if dynamic QR)

2. Customer initiates payment
   └─► POST /api/v1/payments/initiate
       Creates PaymentIntent (status: initiated)

3. Customer confirms with PIN
   └─► POST /api/v1/payments/:id/confirm
       - Validates PIN
       - Creates ledger entries (debit customer, credit merchant)
       - Updates PaymentIntent (status: committed)
       - Publishes real-time event

4. Merchant receives instant notification
   └─► LiveView subscription: "merchant:{id}"
       Shows "Paid ✓" with amount and receipt
```

## API Documentation

### Authentication

```bash
# Register new user
POST /api/v1/auth/register
{
  "phone": "+233241234567",
  "full_name": "Kofi Mensah"
}

# Login (after phone verification)
POST /api/v1/auth/login
{
  "phone": "+233241234567",
  "device_id": "device-uuid"
}
# Returns: { "token": "jwt-token", "user": {...} }
```

### Payments

```bash
# Scan QR code
POST /api/v1/payments/scan
Authorization: Bearer <token>
{
  "qr_data": "base64-encoded-qr-payload"
}

# Initiate payment
POST /api/v1/payments/initiate
Authorization: Bearer <token>
{
  "qr_data": "...",
  "amount": 5000,  # 50 GHS in pesewas
  "idempotency_key": "unique-key"
}

# Confirm payment
POST /api/v1/payments/:id/confirm
Authorization: Bearer <token>
{
  "pin": "1234"
}
```

## Testing

```bash
# Run all tests
mix test

# Run with coverage
mix coveralls.html

# Run specific test file
mix test test/insurledger/payments_test.exs

# Run tests matching pattern
mix test --only integration
```

### Test Coverage Requirements

- Minimum 90% coverage for all new code
- Unit tests for all context functions
- Integration tests for API endpoints
- LiveView tests for merchant console

## Development

### Code Quality

```bash
# Format code
mix format

# Run linter
mix credo --strict

# Type checking
mix dialyzer

# Security scan
mix sobelow
```

### Pre-commit Checklist

```bash
# Run full check before committing
mix precommit
```

This runs: compile (warnings-as-errors) → deps.unlock --unused → format → test

### Git Workflow

1. Create feature branch: `git checkout -b feature/payment-refunds`
2. Make atomic commits: `git commit -m "feat(payments): add refund support"`
3. Run tests: `mix test`
4. Push and create PR: `git push origin HEAD`

## Deployment

### Fly.io (Recommended)

```bash
# Initial setup
fly launch

# Set secrets
fly secrets set SECRET_KEY_BASE=xxx GUARDIAN_SECRET_KEY=xxx

# Deploy
fly deploy
```

### Docker

```bash
# Build image
docker build -t insurledger:latest .

# Run with docker-compose
docker-compose up
```

## Risk & Limits

Default transaction limits (configurable per user/merchant):

| Limit | Value |
|-------|-------|
| Max single transaction | GHS 10,000 |
| Daily transaction limit | GHS 50,000 |
| Max daily transactions | 50 |
| PIN lockout attempts | 5 |
| PIN lockout duration | 30 minutes |

## Security

- All amounts stored in pesewas (integer) to prevent floating-point errors
- PIN hashed with bcrypt (cost factor 12)
- JWT tokens with short expiry + refresh tokens
- Dynamic QR payloads signed with HMAC-SHA256
- All inputs validated at boundary
- SQL injection prevention via Ecto parameterized queries
- XSS prevention via Phoenix HTML escaping

## Contributing

1. Fork the repository
2. Create your feature branch (`git checkout -b feature/amazing-feature`)
3. Write tests first (TDD)
4. Commit changes (`git commit -m 'feat: add amazing feature'`)
5. Push to branch (`git push origin feature/amazing-feature`)
6. Open a Pull Request

## License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.

## Support

- Documentation: `/docs`
- Issues: GitHub Issues
- Email: support@insurledger.app

---

Built with ❤️ in Ghana 🇬🇭
