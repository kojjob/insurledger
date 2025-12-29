# Product Requirements Document (PRD)
# Shika Payments Platform - Ghana

**Version:** 1.0
**Date:** December 2024
**Author:** Product Team
**Status:** Approved for Development

---

## Executive Summary

Shika is a real-time QR-based payment platform designed for Ghana's digital economy. Inspired by India's UPI success, Shika enables instant peer-to-merchant payments using QR codes, providing merchants with real-time payment confirmation and customers with a seamless mobile payment experience.

### Business Objectives

1. Enable instant QR payments for Ghanaian merchants and customers
2. Provide real-time payment confirmation for merchants
3. Ensure financial integrity through double-entry ledger accounting
4. Support Ghana Cedi (GHS) as the primary currency
5. Build a foundation for future P2P and bank integration

---

## Market Context

### Ghana Digital Payments Landscape

- **Mobile Money Penetration:** 40%+ of adults use mobile money
- **Smartphone Adoption:** Growing rapidly, especially in urban areas
- **Pain Points:**
  - Fragmented payment options
  - Slow settlement times
  - Limited merchant acceptance
  - High transaction costs

### Target Market

**Primary:** Small and medium merchants in urban Ghana
- Retail shops
- Restaurants and food vendors
- Service providers
- Market traders

**Secondary:** Individual consumers
- Urban professionals
- Students
- Gig economy workers

---

## Product Vision

> "Make payments as simple as taking a photo"

### Core Value Proposition

| Stakeholder | Value |
|-------------|-------|
| **Merchants** | Instant payment confirmation, reduced cash handling, digital records |
| **Customers** | One-tap payments, transaction history, secure wallet |
| **Platform** | Transaction fees, float interest, premium services |

---

## Feature Requirements

### 1. Customer Mobile Experience

#### 1.1 User Registration
**Priority:** P0 (Must Have)

| Requirement | Description |
|-------------|-------------|
| Phone Registration | Register with Ghana phone number (+233) |
| OTP Verification | SMS-based phone verification |
| PIN Setup | 4-6 digit PIN for transaction authorization |
| KYC Levels | 0=None, 1=Basic (ID), 2=Full (Address proof) |

**Acceptance Criteria:**
- User can register with phone number in under 2 minutes
- OTP delivered within 30 seconds
- PIN encrypted with bcrypt before storage
- User receives GHS 0.00 wallet upon registration

#### 1.2 Wallet Management
**Priority:** P0

| Requirement | Description |
|-------------|-------------|
| View Balance | Display current GHS balance |
| Transaction History | Paginated list of all transactions |
| Top-up | Add funds (mock rail for V1) |
| Mini-statement | Last 10 transactions summary |

**Acceptance Criteria:**
- Balance displayed in GHS with pesewas (e.g., GHS 150.50)
- Transaction history loads within 500ms
- History includes date, amount, merchant/recipient, status

#### 1.3 QR Payment Flow
**Priority:** P0

| Requirement | Description |
|-------------|-------------|
| Scan QR | Camera-based QR code scanning |
| Static QR | Enter amount manually |
| Dynamic QR | Amount pre-filled from QR |
| Confirmation | Review merchant, amount, then enter PIN |
| Receipt | Instant receipt with transaction ID |

**Flow:**
```
Scan QR → Review Details → Enter Amount (if static) → Enter PIN → Payment Complete
```

**Acceptance Criteria:**
- QR scanning response < 1 second
- Payment confirmation < 2 seconds end-to-end
- Failed payment shows clear error message
- Successful payment shows receipt with shareable option

#### 1.4 Device Management
**Priority:** P1 (Should Have)

| Requirement | Description |
|-------------|-------------|
| Multiple Devices | Support multiple registered devices |
| Device Trust | Trust device for faster auth |
| Remote Revoke | Revoke device access remotely |
| Session Management | View active sessions |

---

### 2. Merchant Console

#### 2.1 Merchant Onboarding
**Priority:** P0

| Requirement | Description |
|-------------|-------------|
| Business Profile | Name, category, address |
| Location Setup | Create multiple locations |
| Terminal Creation | Create POS terminals per location |
| Staff Accounts | Owner, Admin, Cashier roles |

**Acceptance Criteria:**
- Merchant can create account in under 5 minutes
- Each terminal gets unique code (e.g., T001)
- Staff roles have appropriate permissions

#### 2.2 Real-Time Dashboard
**Priority:** P0

| Requirement | Description |
|-------------|-------------|
| Today's Summary | Total received, transaction count, average |
| Live Feed | Real-time incoming payments |
| Instant Alert | "Paid ✓" notification with amount |
| Sound Alert | Audio notification for payments |

**Acceptance Criteria:**
- Dashboard updates within 500ms of payment
- Sound plays on each received payment
- "Paid ✓" shows amount and customer reference

#### 2.3 QR Code Management
**Priority:** P0

| Requirement | Description |
|-------------|-------------|
| Static QR | Generate printable static QR per terminal |
| Dynamic QR | Generate time-limited QR with amount |
| QR Download | PNG/SVG download options |
| QR Display | Full-screen mode for customer scanning |

**QR Payload Formats:**
```json
// Static QR
{"t":"TERM001","v":1}

// Dynamic QR (signed)
{
  "t":"TERM001",
  "a":5000,
  "c":"GHS",
  "r":"INV-123",
  "x":1735084800,
  "n":"abc123",
  "v":1
}
```

#### 2.4 Payment History
**Priority:** P0

| Requirement | Description |
|-------------|-------------|
| List View | Paginated payment history |
| Filters | Date range, amount, status |
| Export | CSV export for accounting |
| Search | Search by receipt number |

#### 2.5 Refund Management
**Priority:** P1

| Requirement | Description |
|-------------|-------------|
| Full Refund | Refund complete amount |
| Partial Refund | Refund portion of payment |
| Refund Reason | Mandatory reason field |
| Refund History | Track all refunds |

---

### 3. Ledger & Financial Integrity

#### 3.1 Double-Entry Accounting
**Priority:** P0

| Requirement | Description |
|-------------|-------------|
| Balanced Entries | Every transaction creates balanced debits/credits |
| Append-Only | Entries cannot be modified or deleted |
| Running Balance | Real-time balance calculation |
| Reconciliation | Ability to verify ledger integrity |

**Entry Types:**
- DEBIT: Decreases liability (user wallet), increases asset
- CREDIT: Increases liability (user wallet), decreases asset

#### 3.2 Chart of Accounts
**Priority:** P0

| Account Code | Name | Type |
|--------------|------|------|
| ASSET:WALLET | Customer Wallets | Asset |
| ASSET:MERCHANT_WALLET | Merchant Wallets | Asset |
| LIABILITY:CUSTOMER_BALANCE | Customer Payable | Liability |
| LIABILITY:MERCHANT_BALANCE | Merchant Payable | Liability |
| REVENUE:FEES | Transaction Fees | Revenue |

---

### 4. Risk & Compliance

#### 4.1 Transaction Limits
**Priority:** P0

| Limit Type | Default Value |
|------------|---------------|
| Max Single Transaction | GHS 10,000 |
| Daily Transaction Limit | GHS 50,000 |
| Max Daily Transactions | 50 |
| Monthly Limit | GHS 200,000 |

#### 4.2 Security Controls
**Priority:** P0

| Control | Description |
|---------|-------------|
| PIN Lockout | Lock after 5 failed attempts for 30 minutes |
| Device Binding | New device requires re-verification |
| Velocity Check | Flag unusual transaction patterns |
| Amount Validation | Block transactions exceeding limits |

#### 4.3 Audit Trail
**Priority:** P0

| Requirement | Description |
|-------------|-------------|
| Action Logging | All user/merchant actions logged |
| IP Tracking | Log IP address for each action |
| Device Tracking | Log device for each action |
| Immutable Logs | Audit logs cannot be modified |

---

### 5. Webhooks & Integration

#### 5.1 Merchant Webhooks
**Priority:** P1

| Event | Trigger |
|-------|---------|
| `payment.committed` | Payment successfully processed |
| `payment.refunded` | Refund processed |
| `refund.requested` | Refund request created |

**Webhook Payload:**
```json
{
  "event": "payment.committed",
  "timestamp": "2024-12-24T10:30:00Z",
  "data": {
    "payment_id": "uuid",
    "amount": 5000,
    "currency": "GHS",
    "receipt_number": "RCP-123456",
    "terminal_id": "uuid"
  }
}
```

---

## Non-Functional Requirements

### Performance

| Metric | Target |
|--------|--------|
| Payment Latency | < 2 seconds end-to-end |
| API Response Time | P95 < 200ms |
| Dashboard Update | < 500ms after payment |
| Uptime | 99.9% availability |

### Scalability

| Metric | V1 Target |
|--------|-----------|
| Concurrent Users | 10,000 |
| Transactions/Day | 100,000 |
| Merchants | 5,000 |

### Security

- HTTPS everywhere (TLS 1.3)
- JWT tokens with 1-hour expiry
- Bcrypt password/PIN hashing
- HMAC-SHA256 QR signing
- SQL injection prevention
- XSS protection

---

## Technical Constraints

| Constraint | Rationale |
|------------|-----------|
| PostgreSQL only | Single datastore simplicity, Oban compatibility |
| No Redis | Reduce operational complexity |
| Elixir/Phoenix | Performance, real-time capabilities |
| LiveView | Real-time without WebSocket complexity |

---

## Success Metrics

### V1 Launch (3 months)

| Metric | Target |
|--------|--------|
| Registered Merchants | 100 |
| Registered Users | 1,000 |
| Daily Transactions | 500 |
| Payment Success Rate | > 99% |
| Customer NPS | > 40 |

### 6-Month Goals

| Metric | Target |
|--------|--------|
| Registered Merchants | 1,000 |
| Registered Users | 10,000 |
| Daily Transactions | 5,000 |
| Monthly GMV | GHS 5,000,000 |

---

## Release Plan

### Phase 1: MVP (Weeks 1-6)
- [ ] Ledger context with double-entry accounting
- [ ] User registration and PIN setup
- [ ] Merchant onboarding
- [ ] Static QR payments
- [ ] Real-time merchant dashboard

### Phase 2: Enhanced (Weeks 7-10)
- [ ] Dynamic QR with amounts
- [ ] Refund processing
- [ ] Webhook delivery
- [ ] Transaction limits

### Phase 3: Production (Weeks 11-12)
- [ ] Security hardening
- [ ] Performance optimization
- [ ] Deployment automation
- [ ] Monitoring setup

---

## Appendix

### Glossary

| Term | Definition |
|------|------------|
| Pesewa | 1/100 of Ghana Cedi (smallest unit) |
| GHS | Ghana Cedi (ISO 4217 currency code) |
| Static QR | QR with merchant ID only, amount entered manually |
| Dynamic QR | QR with embedded amount, time-limited |
| Payment Intent | Pre-authorized payment awaiting PIN confirmation |
| Idempotency Key | Unique key preventing duplicate payments |

### Related Documents

- [ARCHITECTURE.md](docs/ARCHITECTURE.md) - System architecture
- [API.md](docs/API.md) - API documentation
- [LEDGER.md](docs/LEDGER.md) - Ledger design
- [SECURITY.md](docs/SECURITY.md) - Security specifications

---

**Document Control**

| Version | Date | Author | Changes |
|---------|------|--------|---------|
| 1.0 | Dec 2024 | Product Team | Initial release |
