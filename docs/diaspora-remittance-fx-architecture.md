# Diaspora Remittance: Multi-Currency & FX Architecture Plan

> **Status**: Deferred to Phase 2
> **Priority**: Future enhancement after domestic P2P is stable
> **Note**: This architecture intentionally avoids banks and regulators - pure P2P model

## Problem Statement

Enable diaspora users (UK, US, EU, Canada, etc.) to send money to West African recipients with:
- Real-time FX rate discovery and locking
- Multiple source currencies (GBP, USD, EUR, CAD)
- Multiple destination currencies (GHS, XOF, NGN, etc.)
- Transparent fee structure
- Pure P2P model (no bank/regulatory dependencies)

## Current State Analysis

### What Exists
- **PaymentOrchestrator**: Routes domestic (GhIPSS) vs cross-border (PAPSS)
- **PAPSS Adapter**: Supports 10 West African countries with hardcoded FX rates
- **Ledger**: Multi-currency account schema (currency field, bigint balances)
- **P2P Module**: Two-phase commit transfer pattern (reusable)

### Gaps Identified
1. **FX rates are hardcoded** (GHS→XOF: 50, GHS→NGN: 130)
2. **No external FX API integration**
3. **No multi-currency wallets** (users can't hold foreign currency)
4. **No FX rate locks/quotes** with expiry
5. **No corridor management** (limits, availability, blackout periods)

---

## Architecture Design

### Phase 1: FX Rate Service (Foundation)

#### 1.1 Currency Master Data
```
lib/shika/fx/currency.ex
```
- ISO 4217 currency codes and metadata
- Decimal precision per currency (GHS: 2, JPY: 0, KWD: 3)
- Smallest unit multiplier (pesewas, kobo, centimes)

#### 1.2 FX Rate Provider Behaviour
```
lib/shika/fx/provider.ex
```
Define behaviour for pluggable FX providers:
- `get_rate(source_currency, target_currency)`
- `get_bulk_rates(base_currency, target_currencies)`
- Providers: Wise API, XE, Open Exchange Rates, Central Bank feeds

#### 1.3 FX Rate Cache & Storage
```
lib/shika/fx/rate_cache.ex
lib/shika/fx/schemas/fx_rate.ex
```
- ETS cache for sub-100ms lookups
- Database persistence for audit trail
- Rate staleness detection (max 15 min for remittance)
- Fallback chain: Cache → DB → Provider → Hardcoded

#### 1.4 FX Rate Schema
```elixir
# priv/repo/migrations/xxx_create_fx_rates.exs
create table(:fx_rates, primary_key: false) do
  add :id, :binary_id, primary_key: true
  add :source_currency, :string, null: false  # "GBP"
  add :target_currency, :string, null: false  # "GHS"
  add :rate, :decimal, precision: 18, scale: 8
  add :inverse_rate, :decimal, precision: 18, scale: 8
  add :provider, :string  # "wise", "xe", "manual"
  add :valid_from, :utc_datetime_usec
  add :valid_until, :utc_datetime_usec
  add :metadata, :map, default: %{}
  timestamps()
end

create index(:fx_rates, [:source_currency, :target_currency, :valid_from])
```

---

### Phase 2: FX Quote System

#### 2.1 Quote Generation
```
lib/shika/fx/quote.ex
```
When user initiates remittance:
1. Fetch current FX rate
2. Apply margin/markup (configurable per corridor)
3. Calculate fees (flat + percentage)
4. Generate locked quote with expiry (5-10 minutes)
5. Return: send_amount, receive_amount, rate, fees, expiry

#### 2.2 Quote Schema
```elixir
# priv/repo/migrations/xxx_create_fx_quotes.exs
create table(:fx_quotes, primary_key: false) do
  add :id, :binary_id, primary_key: true
  add :user_id, references(:users, type: :binary_id)
  add :source_currency, :string, null: false
  add :target_currency, :string, null: false
  add :source_amount, :bigint  # in smallest unit
  add :target_amount, :bigint  # in smallest unit
  add :exchange_rate, :decimal, precision: 18, scale: 8
  add :our_rate, :decimal, precision: 18, scale: 8  # rate shown to user
  add :margin_percent, :decimal, precision: 5, scale: 4
  add :fee_amount, :bigint
  add :fee_currency, :string
  add :provider_quote_id, :string  # if using provider's quote
  add :status, :string, default: "active"  # active, used, expired, cancelled
  add :expires_at, :utc_datetime_usec, null: false
  add :used_at, :utc_datetime_usec
  timestamps()
end
```

#### 2.3 Quote Lock Strategy
Two approaches based on volume:
- **Low volume**: Lock rate at our risk (absorb FX movement)
- **High volume**: Pre-hedge with FX provider, pass locked rate

---

### Phase 3: Corridor Management

#### 3.1 Corridor Configuration
```
lib/shika/fx/corridor.ex
```
Define supported remittance corridors:
```elixir
# priv/repo/migrations/xxx_create_corridors.exs
create table(:corridors, primary_key: false) do
  add :id, :binary_id, primary_key: true
  add :source_country, :string, null: false  # "GB"
  add :source_currency, :string, null: false # "GBP"
  add :target_country, :string, null: false  # "GH"
  add :target_currency, :string, null: false # "GHS"
  add :is_active, :boolean, default: true
  add :min_amount, :bigint  # minimum send amount
  add :max_amount, :bigint  # maximum per transaction
  add :daily_limit, :bigint # per user daily limit
  add :margin_percent, :decimal, precision: 5, scale: 4
  add :flat_fee, :bigint
  add :percent_fee, :decimal, precision: 5, scale: 4
  add :delivery_methods, {:array, :string}  # ["bank", "mobile_money", "cash"]
  add :estimated_delivery_minutes, :integer
  add :compliance_tier_required, :string  # "basic", "verified", "enhanced"
  timestamps()
end
```

#### 3.2 Initial Corridors (MVP)
| Source | Target | Method | Est. Delivery |
|--------|--------|--------|---------------|
| GB→GH | GBP→GHS | Mobile Money, Bank | 5 min |
| US→GH | USD→GHS | Mobile Money, Bank | 5 min |
| EU→GH | EUR→GHS | Mobile Money, Bank | 5 min |
| CA→GH | CAD→GHS | Mobile Money, Bank | 30 min |
| GB→NG | GBP→NGN | Bank | 1 hour |
| US→NG | USD→NGN | Bank | 1 hour |

---

### Phase 4: Pure P2P Liquidity Network (Preferred Approach)

> **This is the preferred model - no banks, no regulators**

#### 4.1 Liquidity Provider (LP) Network
Instead of bank integrations, use a network of local Liquidity Providers:

```
┌─────────────────┐         ┌─────────────────┐
│  Sender (UK)    │         │  Recipient (GH) │
│  Has: GBP       │         │  Wants: GHS     │
└────────┬────────┘         └────────┬────────┘
         │                           │
         ▼                           ▼
┌─────────────────────────────────────────────┐
│           Shika P2P Network                 │
│                                             │
│  ┌─────────────────┐  ┌─────────────────┐  │
│  │   LP in UK      │  │   LP in Ghana   │  │
│  │   Wants: GBP    │←→│   Has: GHS      │  │
│  │   Has: GHS      │  │   Wants: GBP    │  │
│  └─────────────────┘  └─────────────────┘  │
│                                             │
│  Smart matching engine pairs:               │
│  - Diaspora sending home                    │
│  - Africans paying for imports              │
│  - Traders needing FX                       │
└─────────────────────────────────────────────┘
```

#### 4.2 LP Schema
```elixir
create table(:liquidity_providers, primary_key: false) do
  add :id, :binary_id, primary_key: true
  add :user_id, references(:users, type: :binary_id)
  add :source_currency, :string, null: false
  add :target_currency, :string, null: false
  add :available_amount, :bigint, default: 0
  add :min_order, :bigint
  add :max_order, :bigint
  add :rate_markup, :decimal  # Their profit margin
  add :is_active, :boolean, default: true
  add :reputation_score, :decimal
  add :completed_trades, :integer, default: 0
  timestamps()
end
```

#### 4.3 Matching Engine
```elixir
defmodule Shika.FX.Matcher do
  @doc """
  Finds best LP match for a remittance request.
  Considers: rate, reputation, available liquidity, speed
  """
  def find_match(source_currency, target_currency, amount) do
    LiquidityProvider
    |> where([lp], lp.source_currency == ^target_currency)
    |> where([lp], lp.target_currency == ^source_currency)
    |> where([lp], lp.available_amount >= ^amount)
    |> where([lp], lp.is_active == true)
    |> order_by([lp], [asc: lp.rate_markup, desc: lp.reputation_score])
    |> limit(5)
    |> Repo.all()
  end
end
```

---

### Phase 5: Multi-Currency Wallet (Optional Enhancement)

Allow users to hold balances in multiple currencies:

```elixir
# Extend existing ledger accounts
# Each user can have multiple accounts per currency

def create_currency_account(user_id, currency) do
  %LedgerAccount{}
  |> LedgerAccount.changeset(%{
    user_id: user_id,
    currency: currency,
    account_type: "wallet",
    balance: 0
  })
  |> Repo.insert()
end
```

Benefits:
- Pre-fund in source currency when rates are good
- Hold recipient currency for faster delivery
- Reduce FX conversions

---

### Phase 6: Remittance Flow Integration

#### 6.1 Updated Transfer Flow
```
┌─────────────┐     ┌─────────────┐     ┌─────────────┐
│   Sender    │────▶│  Get Quote  │────▶│ Lock Quote  │
│  (Diaspora) │     │  (FX + Fee) │     │  (5 min)    │
└─────────────┘     └─────────────┘     └─────────────┘
                                               │
       ┌───────────────────────────────────────┘
       ▼
┌─────────────┐     ┌─────────────┐     ┌─────────────┐
│   Confirm   │────▶│   Debit     │────▶│  FX Convert │
│   (PIN/2FA) │     │   Sender    │     │  (Internal) │
└─────────────┘     └─────────────┘     └─────────────┘
                                               │
       ┌───────────────────────────────────────┘
       ▼
┌─────────────┐     ┌─────────────┐     ┌─────────────┐
│   Route to  │────▶│   Credit    │────▶│   Notify    │
│  Recipient  │     │  Recipient  │     │   Both      │
└─────────────┘     └─────────────┘     └─────────────┘
```

#### 6.2 RemittanceIntent Schema
```elixir
# Extends P2PTransferIntent pattern for cross-border
create table(:remittance_intents, primary_key: false) do
  add :id, :binary_id, primary_key: true
  add :sender_id, references(:users, type: :binary_id)
  add :quote_id, references(:fx_quotes, type: :binary_id)
  add :corridor_id, references(:corridors, type: :binary_id)

  # Amounts
  add :send_amount, :bigint, null: false
  add :send_currency, :string, null: false
  add :receive_amount, :bigint, null: false
  add :receive_currency, :string, null: false
  add :fee_amount, :bigint
  add :fee_currency, :string

  # Recipient details
  add :recipient_name, :string
  add :recipient_phone, :string
  add :recipient_bank_code, :string
  add :recipient_account_number, :string
  add :delivery_method, :string  # "mobile_money", "bank", "cash"

  # Status tracking
  add :status, :string, default: "initiated"
  add :compliance_status, :string, default: "pending"
  add :payment_status, :string, default: "pending"
  add :delivery_status, :string, default: "pending"

  # References
  add :payment_reference, :string
  add :delivery_reference, :string
  add :idempotency_key, :string, null: false

  timestamps()
end
```

---

### Phase 7: Compliance & Limits

#### 7.1 User Tier System
```elixir
# Compliance tiers affect transaction limits
tiers = %{
  "basic" => %{
    daily_limit: 50_000_00,      # 500 GBP equivalent
    monthly_limit: 150_000_00,   # 1,500 GBP equivalent
    single_tx_limit: 30_000_00   # 300 GBP equivalent
  },
  "verified" => %{
    daily_limit: 300_000_00,     # 3,000 GBP
    monthly_limit: 1_000_000_00, # 10,000 GBP
    single_tx_limit: 100_000_00  # 1,000 GBP
  },
  "enhanced" => %{
    daily_limit: 1_000_000_00,   # 10,000 GBP
    monthly_limit: 5_000_000_00, # 50,000 GBP
    single_tx_limit: 500_000_00  # 5,000 GBP
  }
}
```

#### 7.2 Risk Triggers (Self-Imposed)
- Single transaction > threshold → Additional verification
- Multiple transactions to same recipient → Pattern review
- New corridor usage → Additional verification
- Unusual amount patterns → Hold for review

---

## Implementation Roadmap

### Step 1: FX Rate Infrastructure (Week 1-2)
- [ ] Create `Shika.FX` context
- [ ] Implement currency module with ISO 4217 data
- [ ] Create fx_rates migration and schema
- [ ] Build rate cache with ETS
- [ ] Implement provider behaviour (start with manual rates)
- [ ] Tests: Rate fetching, caching, staleness

### Step 2: Quote System (Week 2-3)
- [ ] Create fx_quotes migration and schema
- [ ] Implement quote generation with margin calculation
- [ ] Build quote locking mechanism
- [ ] Implement quote expiry handling
- [ ] Tests: Quote generation, locking, expiry

### Step 3: Corridor Management (Week 3-4)
- [ ] Create corridors migration and schema
- [ ] Seed initial corridors (GB/US/EU → GH)
- [ ] Implement corridor validation
- [ ] Add limit checking per corridor
- [ ] Tests: Corridor validation, limits

### Step 4: LP Network (Week 4-5)
- [ ] Create `Shika.FX.LiquidityProvider` context
- [ ] Create liquidity_providers migration
- [ ] Implement matching engine
- [ ] Build LP onboarding flow
- [ ] Tests: Matching, LP management

### Step 5: Remittance Module (Week 5-6)
- [ ] Create `Shika.Remittance` context
- [ ] Create remittance_intents migration
- [ ] Implement two-phase remittance flow
- [ ] Integrate with P2P and LP network
- [ ] Add delivery method routing
- [ ] Tests: Full remittance flow

### Step 6: External FX Provider (Week 6-7) - Optional
- [ ] Implement Wise API adapter (if needed for rate reference)
- [ ] Add fallback chain logic
- [ ] Implement rate monitoring/alerts
- [ ] Tests: Provider integration, fallbacks

---

## Files to Create/Modify

### New Files
```
lib/shika/fx/
├── fx.ex                    # Main FX context
├── currency.ex              # Currency definitions
├── rate_cache.ex            # ETS cache
├── provider.ex              # Provider behaviour
├── providers/
│   ├── manual.ex           # Manual rate entry
│   └── wise.ex             # Wise API (optional)
├── quote.ex                 # Quote generation
├── corridor.ex              # Corridor management
├── liquidity_provider.ex    # LP management
└── matcher.ex               # LP matching engine

lib/shika/fx/schemas/
├── fx_rate.ex
├── fx_quote.ex
├── corridor.ex
└── liquidity_provider.ex

lib/shika/remittance/
├── remittance.ex            # Main context
├── intent.ex                # RemittanceIntent schema
└── delivery_router.ex       # Route to delivery method

priv/repo/migrations/
├── xxx_create_fx_rates.exs
├── xxx_create_fx_quotes.exs
├── xxx_create_corridors.exs
├── xxx_create_liquidity_providers.exs
└── xxx_create_remittance_intents.exs
```

### Files to Modify
```
lib/shika/payment_orchestrator.ex
  - Replace hardcoded FX rates with FX.get_rate/2
  - Add remittance routing logic

lib/shika/adapters/papss.ex
  - Remove hardcoded rates
  - Use FX quote for conversions
```

---

## Decision Points for Review

1. **FX Risk**: Who bears the risk if rate moves between quote and settlement?
   - Recommendation: Platform absorbs for locked quotes (build margin into rate)

2. **Provider Priority**: Which FX provider to integrate first?
   - Recommendation: Start with manual rates, use market rates as reference only

3. **Quote Expiry**: How long should quotes be valid?
   - Recommendation: 5 minutes for instant, 10 minutes for scheduled

4. **Multi-Currency Wallets**: Enable in MVP or defer?
   - Recommendation: Defer to Phase 2, adds complexity

5. **Delivery Methods**: Which to support first?
   - Recommendation: P2P only initially (no bank/mobile money integration)

---

## Success Metrics

- FX rate staleness < 15 minutes
- Quote-to-completion conversion > 60%
- Average delivery time < target per corridor
- FX loss from rate movement < 0.2% of volume
- LP network coverage for top 5 corridors

---

## Appendix: Pure P2P Philosophy

This architecture intentionally avoids:
- **Banks**: No bank account requirements, no SWIFT/IBAN
- **Regulators**: No money transmitter licenses required (P2P model)
- **Custodial risk**: Users control their own funds

Key advantages:
- Lower fees (no bank intermediaries)
- Faster settlement (no clearing house delays)
- More inclusive (no bank account required)
- True decentralization

The LP network creates liquidity through natural demand matching:
- Diaspora sending home ↔ Importers paying for goods
- Tourists ↔ Exporters receiving payments
- Freelancers ↔ Businesses paying contractors
