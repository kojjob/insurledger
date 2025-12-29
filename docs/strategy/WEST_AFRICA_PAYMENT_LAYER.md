# Comprehensive Strategy: A UPI-like Payment Layer for West Africa

## 1. Executive Summary

This document outlines an enhanced strategy for launching a UPI-like payment system in Ghana and neighboring West African countries. The core of the strategy is a **hybrid, smart-payment layer** that leverages existing mobile money infrastructure rather than creating a new, closed-loop wallet from scratch. This approach significantly lowers regulatory barriers and user adoption friction, aligning with the project's "plug-and-play" objective.

Instead of requiring users to fund a proprietary wallet, the application will connect to their existing mobile money accounts (e.g., MTN MoMo, Vodafone Cash). It will provide a modern, QR-code-based user experience for both consumers and merchants, while orchestrating payments behind the scenes using established, interoperable payment rails like Ghana's Mobile Money Interoperability (MMI) and the Pan-African Payment and Settlement System (PAPSS).

This model allows the venture to operate under a **Payment Service Provider (PSP) license**, avoiding the more stringent and capital-intensive requirements of an Electronic Money Issuer (EMI) license. The fastest path to market involves focusing on delivering a superior user experience and value-added services for merchants, building a user base and transaction volume that can be leveraged for future expansion and interoperability plays.

---

## 2. Analysis of the West African Payment Ecosystem

Our research into the payment landscape of Ghana and the broader West African region reveals several key insights that directly inform our proposed strategy.

### 2.1. Ghana: A Market Ripe for a Smart Layer

Ghana's payment ecosystem is characterized by high mobile money penetration and a sophisticated, interoperable national infrastructure managed by GhIPSS.

> The Ghana Interbank Payment and Settlement Systems Limited (GhIPSS) is a wholly-owned subsidiary of the Bank of Ghana. It was incorporated in May 2007 with a mandate to implement and manage interoperable payment system infrastructures for banks and non-bank financial institutions in Ghana. [1]

Key components of this infrastructure include:

*   **Mobile Money Interoperability (MMI):** Launched in 2018, MMI enables seamless, real-time fund transfers between all mobile money wallets and from wallets to bank accounts. [2]
*   **GhQR:** A universal QR code standard that allows a single QR code to accept payments from various funding sources, including mobile money wallets and bank accounts. [3]

This existing interoperability means the foundational rails for a UPI-like system are already in place. However, the user experience often remains fragmented and reliant on USSD codes, which can be cumbersome. This presents a clear opportunity for a user-friendly application to act as a smart layer, providing a modern interface while leveraging the robust backend infrastructure that GhIPSS provides.

### 2.2. The WAEMU Region and Cross-Border Payments

The neighboring Francophone countries (Côte d'Ivoire, Burkina Faso, Togo, etc.) operate under a different regulatory body, the BCEAO, and use a common currency, the CFA Franc. While this simplifies payments within the WAEMU zone, it creates friction for transactions with Ghana (which uses the Cedi).

The **Pan-African Payment and Settlement System (PAPSS)** is the designated solution to this problem.

> PAPSS enables instant and secure cross-border payments in local currencies across Africa. It eliminates the need to convert local currencies into hard currencies, a process that adds cost and days to transaction times. [4]

Both Ghana and Nigeria's central banks are founding members of PAPSS, with most other regional central banks also connected. [5] This means a payment solution in Ghana can leverage PAPSS to facilitate cross-border transactions with neighboring countries without building complex, bilateral integrations. This is a cornerstone of our regional expansion plan.

### 2.3. Lessons from Successful "Plug-and-Play" Models

The success of fintechs like **Wave** in the WAEMU region provides a powerful blueprint. Wave disrupted the market by offering a simple, app-based, low-cost service. Critically, they achieved this not by becoming a bank, but by partnering with one (UBA) to leverage existing licenses. [6]

> Wave's model was disruptive from the start. Users could deposit or withdraw at agent locations for free. Transfers through the app carried a flat 1 percent fee, a fraction of what competitors charged. [6]

This demonstrates that a "plug-and-play" model that focuses on superior user experience and affordability, while operating on top of existing licensed infrastructure, is the most effective path to scaling in this market.

---

## 3. The Enhanced "Smart Layer" Strategy

Based on the analysis, we propose a pivot from the initial "closed-loop wallet" (Option A) to a **Hybrid Smart Layer** model.

| Aspect | Traditional Closed-Loop Wallet | Hybrid Smart Layer (Proposed) |
| :--- | :--- | :--- |
| **User Funding** | User must cash-in to a new, proprietary wallet. | User links their existing MoMo/bank account. No pre-funding needed. |
| **Core Value** | A new payment ecosystem. | A unified, superior UX for all existing payment accounts. |
| **Regulatory Path** | Requires full EMI license (high barrier). | Requires PSP Enhanced license (lower barrier). |
| **Adoption Hurdle** | High. Users must trust and fund a new wallet. | Low. Users continue to use their trusted MoMo accounts. |
| **Interoperability** | Built later by connecting the wallet to others. | Built-in from Day 1 by leveraging MMI and PAPSS. |

### 3.1. How It Works: The User and Merchant Journey

1.  **Onboarding:** The user downloads the app and links their existing mobile money account(s) by completing a simple authorization process.
2.  **Payment (P2M):** The user scans a merchant's QR code with the app. The app displays the merchant's details and prompts for the amount. The user confirms with their PIN or biometrics.
3.  **Orchestration:** The app, operating as a licensed PSP, initiates a transaction on the GhIPSS MMI rails, pulling funds from the user's linked MoMo wallet and crediting the merchant's account instantly.
4.  **Confirmation:** Both the user and the merchant receive an instant, in-app notification of the successful payment, powered by Phoenix Channels for a magical, real-time feel.
5.  **Cross-Border:** When a user in Ghana pays a merchant in Côte d'Ivoire, the orchestration layer routes the transaction through PAPSS, handling currency conversion seamlessly.

---

## 4. Technical Architecture

The proposed architecture builds directly on the Elixir/Phoenix foundation from the initial prompt, with key modifications to the payment and ledger components.

```mermaid
graph TD
    subgraph User App (React Native)
        A[QR Scanner] --> B{Confirm Payment};
        B --> C[PIN/Biometric Auth];
    end

    subgraph Merchant App/Portal (Phoenix LiveView)
        D[Real-time Dashboard] -- Receives update --- E(Phoenix Channel);
    end

    subgraph Phoenix Backend (Elixir)
        C --> F{Payment Orchestrator};
        F -- Initiates --> G[GhIPSS MMI Adapter];
        F -- Initiates --> H[PAPSS Adapter];
        F -- Records --> I[Shadow Ledger];
        J[QR Service] --> A;
        K[Identity & Risk] --> F;
        L[Notifications] -- Pushes to --> E;
        F -- Triggers --> L;
    end

    subgraph External Rails
        G --> M[Ghana MMI Switch];
        H --> N[PAPSS Switch];
        M --> O[User's MoMo Wallet];
        M --> P[Merchant's Account];
        N --> Q[Cross-border Beneficiary];
    end
```

### Key Architectural Components

#### 4.1. Payment Orchestrator

The brain of the system. It determines the correct payment rail (MMI for domestic, PAPSS for cross-border) and constructs the necessary API calls or USSD commands to execute the payment.

```elixir
defmodule Shika.PaymentOrchestrator do
  @moduledoc """
  Orchestrates payments across different payment rails based on
  transaction type and destination.
  """

  alias Shika.Adapters.{GhIPSS, PAPSS}
  alias Shika.Ledger

  def execute_payment(%{type: :domestic} = intent) do
    with {:ok, mmi_ref} <- GhIPSS.initiate_transfer(intent),
         {:ok, entry} <- Ledger.record_shadow_entry(intent, mmi_ref) do
      {:ok, %{reference: mmi_ref, ledger_entry: entry}}
    end
  end

  def execute_payment(%{type: :cross_border, destination_country: country} = intent) do
    with {:ok, papss_ref} <- PAPSS.initiate_transfer(intent, country),
         {:ok, entry} <- Ledger.record_shadow_entry(intent, papss_ref) do
      {:ok, %{reference: papss_ref, ledger_entry: entry}}
    end
  end
end
```

#### 4.2. Shadow Ledger

A double-entry ledger that mirrors all transactions. It does *not* hold actual funds but provides a unified transaction history, enables instant dispute resolution, and powers analytics. This is crucial for maintaining data integrity and providing value-added services.

```elixir
defmodule Shika.ShadowLedger do
  @moduledoc """
  Shadow ledger for mirroring external transactions.
  Does NOT hold actual funds - used for reconciliation,
  analytics, and dispute resolution.
  """

  alias Shika.Ledger.Entry
  alias Shika.Repo

  def record_shadow_entry(intent, external_reference) do
    %Entry{}
    |> Entry.changeset(%{
      transaction_id: intent.id,
      external_reference: external_reference,
      source_account: intent.source_linked_account_id,
      destination_account: intent.destination_account_id,
      amount: intent.amount,
      currency: intent.currency,
      rail_type: determine_rail(intent),
      status: :pending_confirmation
    })
    |> Repo.insert()
  end
end
```

#### 4.3. Payment Rail Adapters (GhIPSS MMI, PAPSS)

These modules abstract the complexity of interacting with the external payment switches. They are responsible for authentication, message formatting (e.g., ISO 20022), and handling callbacks.

```elixir
defmodule Shika.Adapters.GhIPSS do
  @moduledoc """
  Adapter for Ghana Interbank Payment and Settlement Systems.
  Handles MMI (Mobile Money Interoperability) transactions.
  """

  @behaviour Shika.Adapters.PaymentRail

  def initiate_transfer(intent) do
    payload = build_mmi_payload(intent)

    case post_to_mmi_switch(payload) do
      {:ok, %{reference: ref, status: "PENDING"}} ->
        {:ok, ref}
      {:error, reason} ->
        {:error, {:mmi_error, reason}}
    end
  end

  def verify_transaction(reference) do
    # Poll or receive callback from MMI switch
  end

  defp build_mmi_payload(intent) do
    %{
      source_wallet: intent.source_momo_number,
      destination_wallet: intent.destination_momo_number,
      amount: intent.amount,
      currency: "GHS",
      reference: intent.idempotency_key,
      timestamp: DateTime.utc_now()
    }
  end
end
```

#### 4.4. QR Service

Generates a universal QR code for merchants that is compatible with the GhQR standard but contains additional metadata for our app to provide an enhanced experience.

#### 4.5. Real-time Notifications

Phoenix Channels and LiveView are used to provide instant payment confirmations to both user and merchant devices, a key differentiator from the lag of SMS-based alerts.

---

## 5. Monetization Model: Value-Centric and Scalable

The proposed "Hybrid Smart Layer" model enables a flexible, multi-pronged monetization strategy that focuses on providing tangible value to merchants while keeping core consumer services free to maximize adoption. The primary revenue streams are designed to be sustainable and scalable across the West African region.

### 5.1. Merchant-Focused Revenue Streams

The primary target for monetization is the merchant, who directly benefits from the streamlined payment process, instant settlement, and data insights.

| Revenue Stream | Model | Pricing Strategy | Rationale |
| :--- | :--- | :--- | :--- |
| **Transaction Fees** | Merchant Discount Rate (MDR) | 0.5% - 1.0% per transaction | Competitively priced below traditional card fees. This fee covers our own transaction costs on the MMI/PAPSS rails while generating a scalable, volume-based income. |
| **Merchant SaaS Bundle** | Freemium Subscription | **Free Tier:** Basic payment acceptance, transaction history, instant notifications.<br>**Premium Tier (€5-€10/month):** Advanced sales analytics, customer insights, staff accounts, digital invoicing, basic inventory tracking. | The free tier drives merchant adoption. The premium SaaS bundle creates a stable, recurring revenue stream by offering tools that help merchants run their business more effectively. |
| **Value-Added Services (VAS)** | A La Carte / Pay-per-use | **Targeted Promotions:** Fee for merchants to push offers to app users.<br>**API Access:** Fees for larger businesses to integrate our payment API into their systems. | Opens new revenue lines by leveraging the platform's growing user base and technical capabilities. |

### 5.2. Consumer-Focused Revenue (Future-State)

To encourage rapid user growth, all core peer-to-peer (P2P) and peer-to-merchant (P2M) transactions for consumers will be **free**. This follows the successful model of disruptors like Wave. Future revenue from consumers will come from optional, value-added services.

*   **Cross-Border Remittance:** A small, transparent fee (e.g., 1-2%) on personal remittances between Ghana and neighboring countries, leveraging the PAPSS integration. This will still be significantly cheaper than traditional remittance channels.
*   **Bill Payments & Top-ups:** A nominal convenience fee for paying utility bills, TV subscriptions, or buying airtime through the app.
*   **Financial Services Marketplace:** Referral fees from partnerships with licensed credit providers for offering micro-loans, insurance, or savings products to users based on their transaction history (with user consent).

---

## 6. Regional Expansion Roadmap

The expansion strategy is phased, starting with Ghana as the beachhead market to prove the model before scaling regionally. The use of PAPSS is central to enabling efficient cross-border functionality from Day 1.

### Phase 1: Ghana Launch & Validation (Months 0-9)

*   **Objective:** Achieve product-market fit and establish a strong user base in Ghana's urban centers.
*   **Key Actions:**
    1.  **Licensing:** Secure the **PSP Enhanced License** from the Bank of Ghana.
    2.  **Technical MVP:** Build the consumer and merchant apps with core integration to GhIPSS MMI and GhQR.
    3.  **Go-to-Market (Accra & Kumasi):** Focus on high-density merchant areas (e.g., Makola Market, Kejetia Market). Deploy a field team to onboard merchants, demonstrating the ease of use and instant settlement.
    4.  **User Acquisition:** Drive consumer downloads through merchant-centric promotions and a referral program.
*   **Success Metrics:** 100,000 active users; 5,000 active merchants; positive feedback on UX.

### Phase 2: Ghana National Scale & Cross-Border Pilot (Months 10-18)

*   **Objective:** Become a major payment player in Ghana and validate the cross-border payment model.
*   **Key Actions:**
    1.  **National Rollout:** Expand agent network and marketing to all major towns in Ghana.
    2.  **PAPSS Integration:** Activate the PAPSS adapter for cross-border transactions.
    3.  **Côte d'Ivoire Pilot:** Launch a pilot program in Abidjan. Since we are not an EMI, we can partner with a local licensed institution (similar to Wave's UBA partnership) to settle payments. This allows us to enter the market without needing a direct BCEAO license initially.
    4.  **Feature Enhancement:** Launch the Premium Merchant SaaS bundle based on feedback from early adopters.
*   **Success Metrics:** 1 million active users in Ghana; 50,000 merchants; 10,000 successful cross-border transactions.

### Phase 3: Full West African Expansion (Months 19+)

*   **Objective:** Establish a presence in all key ECOWAS markets.
*   **Key Actions:**
    1.  **WAEMU Hub (Côte d'Ivoire):** Formalize operations in Côte d'Ivoire, potentially seeking a direct license from the BCEAO once significant volume is established.
    2.  **Nigeria Entry:** Replicate the model in Nigeria, integrating with the NIBSS Instant Payment (NIP) system. This is a major market that requires a dedicated strategy.
    3.  **Francophone Rollout:** Expand from Côte d'Ivoire into other WAEMU countries (Senegal, Burkina Faso, Togo) using the same bank-partnership model and leveraging the common currency (CFA).
    4.  **Ecosystem Development:** Launch consumer VAS (remittance, bill pay) and open APIs for third-party developers.
*   **Long-Term Vision:** Become the de-facto "Venmo for West Africa"—a unified, interoperable payment layer that simplifies commerce across the entire ECOWAS region.

---

## 7. Regulatory & Licensing Strategy

### 7.1. Ghana - PSP Enhanced License

| Requirement | Details |
| :--- | :--- |
| **License Type** | Payment Service Provider (PSP) Enhanced |
| **Regulator** | Bank of Ghana (BoG) |
| **Capital Requirement** | GHS 500,000 (significantly lower than EMI) |
| **Key Activities** | Payment initiation, account aggregation, merchant acquiring |
| **Timeline** | 3-6 months for approval |

### 7.2. Cross-Border - PAPSS Connection

*   **Direct Connection:** Through a licensed commercial bank partner in Ghana
*   **Settlement:** Via correspondent banking relationships already established by PAPSS participants
*   **Compliance:** AML/KYC requirements per PAPSS guidelines

### 7.3. WAEMU Region - Partnership Model

*   Partner with local licensed financial institutions (e.g., UBA, Ecobank)
*   Operate under their PSP umbrella initially
*   Build transaction volume before pursuing direct BCEAO license

---

## 8. Risk Analysis & Mitigation

### 8.1. Regulatory Risks

| Risk | Likelihood | Impact | Mitigation |
| :--- | :--- | :--- | :--- |
| License delays | Medium | High | Early engagement with BoG; hire experienced regulatory counsel |
| Cross-border restrictions | Low | High | Use PAPSS rails which have central bank backing |
| Changing regulations | Medium | Medium | Maintain flexible architecture; active industry association membership |

### 8.2. Technical Risks

| Risk | Likelihood | Impact | Mitigation |
| :--- | :--- | :--- | :--- |
| MMI downtime | Low | High | Implement circuit breakers; clear user messaging for degraded service |
| PAPSS integration complexity | Medium | Medium | Start with simple use cases; dedicated integration team |
| Security breach | Low | Critical | SOC 2 compliance; regular penetration testing; insurance coverage |

### 8.3. Market Risks

| Risk | Likelihood | Impact | Mitigation |
| :--- | :--- | :--- | :--- |
| MNO competition | Medium | High | Focus on merchant value-adds they can't offer; maintain low fees |
| Low merchant adoption | Medium | High | Field sales team; strong onboarding support; clear ROI demonstration |
| Bank partner withdrawal | Low | High | Diversify partnerships; maintain direct licensing optionality |

---

## 9. Conclusion and Next Steps

By adopting a **Hybrid Smart Layer** strategy, we can deliver a superior, UPI-like payment experience in Ghana and West Africa while minimizing regulatory overhead and accelerating time-to-market. This approach leverages the region's existing, robust payment infrastructure as a strength rather than an obstacle.

### Immediate Next Steps

1. **Licensing:** Begin the application process for a **PSP Enhanced license** with the Bank of Ghana
2. **Technical MVP:** Develop the MVP based on the proposed technical architecture
3. **Partnership Outreach:** Engage potential bank partners (UBA, Ecobank, Stanbic) for PAPSS connectivity
4. **Market Research:** Conduct detailed merchant research in Accra and Kumasi target areas
5. **Team Building:** Hire key positions (CTO, Head of Compliance, Head of Business Development)

The initial focus should be on the Ghanaian market, using it as a blueprint for rapid expansion into neighboring countries via the PAPSS rails.

---

## 10. References

[1]: GhIPSS. (n.d.). *About GhIPSS*. Retrieved from https://www.ghipss.net/about/ghipss

[2]: GhIPSS. (n.d.). *Mobile Money Interoperability*. Retrieved from https://ghipss.net/services/real-time-payments/mobile-money-interoperability

[3]: GhIPSS. (n.d.). *Ghana's Universal QR Code*. Retrieved from https://ghipss.net/services/real-time-payments/ghana-s-universal-qr-code

[4]: PAPSS. (n.d.). *How it works*. Retrieved from https://papss.com/how-it-works/

[5]: PAPSS. (n.d.). *Network*. Retrieved from https://papss.com/network/

[6]: TriplePundit. (2025, November 10). *A Zero-Fee Mobile Banking Model is Redefining Financial Inclusion in Côte d'Ivoire*. Retrieved from https://triplepundit.com/2025/wave-mobile-money-cote-divoire/

---

**Document Control**

| Version | Date | Author | Changes |
|---------|------|--------|---------|
| 1.0 | December 2024 | Strategy Team | Initial release |
