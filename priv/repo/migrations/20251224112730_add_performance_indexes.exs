defmodule InsurLedger.Repo.Migrations.AddPerformanceIndexes do
  @moduledoc """
  Performance indexes for scaling to 1M+ concurrent users.

  Strategy:
  - Partial indexes for status-filtered queries (most lookups target active records)
  - Composite indexes for hot path queries (terminal → location → merchant join)
  - Covering indexes to avoid table lookups where possible

  Expected impact:
  - 50-80% reduction in index scan time for active record lookups
  - Reduced index size improves cache hit rates
  - Lower write overhead vs full indexes
  """
  use Ecto.Migration

  @disable_ddl_transaction true
  @disable_migration_lock true

  def change do
    # ==========================================================================
    # TERMINALS - Hot Path for QR Payment Lookups
    # ==========================================================================

    # Partial index: Most lookups are for active terminals
    # The existing index on terminal_id scans all records, this is selective
    create_if_not_exists index(
      :terminals,
      [:terminal_id],
      where: "status = 'active'",
      name: :terminals_active_terminal_id_idx,
      concurrently: true
    )

    # Composite index for the join pattern: terminal → location
    # Covers the location_id foreign key lookup for active terminals
    create_if_not_exists index(
      :terminals,
      [:location_id, :terminal_id],
      where: "status = 'active'",
      name: :terminals_active_location_terminal_idx,
      concurrently: true
    )

    # ==========================================================================
    # MERCHANTS - Status Filtering
    # ==========================================================================

    # Partial index: Most lookups are for active merchants
    create_if_not_exists index(
      :merchants,
      [:id],
      where: "status = 'active'",
      name: :merchants_active_id_idx,
      concurrently: true
    )

    # ==========================================================================
    # LOCATIONS - Join Optimization
    # ==========================================================================

    # Composite index for location → merchant join
    # Speeds up the second part of terminal → location → merchant
    create_if_not_exists index(
      :locations,
      [:id, :merchant_id],
      name: :locations_id_merchant_idx,
      concurrently: true
    )

    # ==========================================================================
    # PAYMENT INTENTS - Expiry Worker & Status Queries
    # ==========================================================================

    # Partial index for pending intents (used by ExpireIntentsWorker)
    # Much smaller than full status index since most intents are completed
    create_if_not_exists index(
      :payment_intents,
      [:expires_at],
      where: "status = 'pending'",
      name: :payment_intents_pending_expires_idx,
      concurrently: true
    )

    # Partial index for QR reference lookups on pending intents
    create_if_not_exists index(
      :payment_intents,
      [:qr_reference],
      where: "status = 'pending' AND qr_reference IS NOT NULL",
      name: :payment_intents_pending_qr_ref_idx,
      concurrently: true
    )

    # ==========================================================================
    # MERCHANT PAYMENTS - Reporting & Reconciliation
    # ==========================================================================

    # Partial index for pending payments (reconciliation worker)
    create_if_not_exists index(
      :merchant_payments,
      [:inserted_at],
      where: "status = 'pending'",
      name: :merchant_payments_pending_inserted_idx,
      concurrently: true
    )

    # ==========================================================================
    # LEDGER ENTRIES - Audit & Balance Queries
    # ==========================================================================

    # Composite index for account balance queries (most frequent ledger operation)
    create_if_not_exists index(
      :ledger_entries,
      [:account_id, :inserted_at],
      name: :ledger_entries_account_inserted_idx,
      concurrently: true
    )

    # ==========================================================================
    # SESSIONS - Token Validation
    # ==========================================================================

    # Partial index for active sessions (authentication hot path)
    # JWT token validation checks token_jti against non-revoked sessions
    create_if_not_exists index(
      :sessions,
      [:token_jti],
      where: "revoked_at IS NULL",
      name: :sessions_active_token_jti_idx,
      concurrently: true
    )

    # User's active sessions lookup (for session management)
    create_if_not_exists index(
      :sessions,
      [:user_id, :expires_at],
      where: "revoked_at IS NULL",
      name: :sessions_user_active_idx,
      concurrently: true
    )

    # ==========================================================================
    # DEVICES - Active Device Verification
    # ==========================================================================

    # Partial index for active devices per user
    create_if_not_exists index(
      :devices,
      [:user_id, :device_id],
      where: "status = 'active'",
      name: :devices_user_active_idx,
      concurrently: true
    )
  end
end
