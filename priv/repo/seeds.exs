# Script for populating the database. You can run it as:
#
#     mix run priv/repo/seeds.exs
#
# Inside the script, you can read and write to any of your
# repositories directly:
#
#     InsurLedger.Repo.insert!(%InsurLedger.SomeSchema{})
#
# We recommend using the bang functions (`insert!`, `update!`
# and so on) as they will fail if something goes wrong.

alias InsurLedger.{Accounts, Merchants, Repo}

IO.puts("🌱 Seeding InsurLedger database...")

# ============================================================================
# Create Test User (Merchant Owner)
# ============================================================================

IO.puts("Creating test user...")

# Check if test user already exists
test_user =
  case Accounts.get_user_by_phone("+233244000001") do
    {:ok, user} ->
      IO.puts("  ✓ Test user already exists")
      user

    {:error, :not_found} ->
      {:ok, user} =
        Accounts.register_user(%{
          phone: "+233244000001",
          pin: "1234",
          pin_confirmation: "1234",
          first_name: "Test",
          last_name: "Merchant"
        })

      # Verify the user so they're active
      {:ok, user} = Accounts.verify_phone(user)
      IO.puts("  ✓ Created test user: #{user.phone}")
      user
  end

# ============================================================================
# Create Test Merchant
# ============================================================================

IO.puts("Creating test merchant...")

# Check if test merchant already exists
test_merchant =
  case Merchants.list_merchants_for_owner(test_user.id) do
    [merchant | _] ->
      IO.puts("  ✓ Test merchant already exists: #{merchant.business_name}")
      merchant

    [] ->
      {:ok, merchant} =
        Merchants.create_merchant(%{
          business_name: "Kofi's Coffee Shop",
          business_type: :food_beverage,
          owner_id: test_user.id,
          owner_phone: test_user.phone,
          owner_email: "kofi@example.com",
          address: "123 Main Street",
          city: "Accra",
          region: "Greater Accra"
        })

      # Verify the merchant so they're active
      {:ok, merchant} = Merchants.verify_merchant(merchant)
      IO.puts("  ✓ Created test merchant: #{merchant.business_name}")
      IO.puts("    Merchant ID: #{merchant.id}")
      IO.puts("    Merchant Code: #{merchant.merchant_code}")
      merchant
  end

# ============================================================================
# Create Test Location
# ============================================================================

IO.puts("Creating test location...")

test_location =
  case Merchants.list_merchant_locations(test_merchant) do
    [location | _] ->
      IO.puts("  ✓ Test location already exists: #{location.name}")
      location

    [] ->
      {:ok, location} =
        Merchants.create_location(test_merchant, %{
          name: "Main Branch",
          address: "123 Main Street",
          city: "Accra",
          region: "Greater Accra",
          latitude: 5.6037,
          longitude: -0.1870
        })

      IO.puts("  ✓ Created test location: #{location.name}")
      location
  end

# ============================================================================
# Create Test Terminal
# ============================================================================

IO.puts("Creating test terminal...")

test_terminal =
  case Merchants.list_location_terminals(test_location) do
    [terminal | _] ->
      IO.puts("  ✓ Test terminal already exists: #{terminal.name}")
      terminal

    [] ->
      {:ok, terminal} =
        Merchants.create_terminal(test_location, %{
          name: "Counter 1",
          terminal_type: :qr_static
        })

      IO.puts("  ✓ Created test terminal: #{terminal.name}")
      IO.puts("    Terminal ID: #{terminal.terminal_id}")
      terminal
  end

# ============================================================================
# Summary
# ============================================================================

IO.puts("")
IO.puts("🎉 Seeding complete!")
IO.puts("")
IO.puts("Test Credentials:")
IO.puts("  Phone: #{test_user.phone}")
IO.puts("  PIN: 1234")
IO.puts("")
IO.puts("Merchant Console URL:")
IO.puts("  http://localhost:4000/merchant/dashboard/#{test_merchant.id}")
IO.puts("")
IO.puts("Direct Links:")
IO.puts("  Dashboard:     http://localhost:4000/merchant/dashboard/#{test_merchant.id}")
IO.puts("  Transactions:  http://localhost:4000/merchant/transactions/#{test_merchant.id}")
IO.puts("  Settings:      http://localhost:4000/merchant/settings/#{test_merchant.id}")
IO.puts("  QR Codes:      http://localhost:4000/merchant/qr-codes/#{test_merchant.id}")
IO.puts("  Settlements:   http://localhost:4000/merchant/settlements/#{test_merchant.id}")
IO.puts("  Analytics:     http://localhost:4000/merchant/analytics/#{test_merchant.id}")
IO.puts("  Exports:       http://localhost:4000/merchant/exports/#{test_merchant.id}")
