# Dashboard Test Data Seeds
# Run with: mix run priv/repo/seeds/dashboard_test_data.exs
#
# This creates a test merchant with sample payments to demonstrate
# the real-time dashboard functionality.

alias InsurLedger.Repo
alias InsurLedger.Accounts.User
alias InsurLedger.Ledger.Account
alias InsurLedger.Merchants.{Merchant, Location, Terminal}
alias InsurLedger.MerchantConsole
alias InsurLedger.MerchantConsole.MerchantPayment

require Logger

Logger.info("🌱 Starting dashboard test data seed...")

# ============================================================================
# Step 1: Create the merchant owner (User)
# ============================================================================
Logger.info("Creating merchant owner...")

owner_attrs = %{
  phone: "+233244000001",
  pin: "1234",
  pin_confirmation: "1234",
  first_name: "Kofi",
  last_name: "Mensah"
}

owner =
  case Repo.get_by(User, phone: owner_attrs.phone) do
    nil ->
      %User{}
      |> User.registration_changeset(owner_attrs)
      |> Ecto.Changeset.put_change(:status, :active)
      |> Ecto.Changeset.put_change(:phone_verified_at, DateTime.utc_now() |> DateTime.truncate(:second))
      |> Repo.insert!()

    existing ->
      Logger.info("  → Owner already exists")
      existing
  end

Logger.info("  ✓ Owner: #{owner.first_name} #{owner.last_name} (#{owner.phone})")

# ============================================================================
# Step 2: Create settlement account for the merchant
# ============================================================================
Logger.info("Creating settlement account...")

settlement_account_code = "MCH-SETTLE-#{:crypto.strong_rand_bytes(4) |> Base.encode16()}"

settlement_account =
  %Account{}
  |> Account.changeset(%{
    code: settlement_account_code,
    name: "Kofi's Shop Settlement",
    account_type: :liability,
    currency: "GHS",
    balance: 125_000_00  # GHS 125,000.00 starting balance
  })
  |> Repo.insert!()

Logger.info("  ✓ Settlement Account: #{settlement_account.code} (Balance: GHS #{settlement_account.balance / 100})")

# ============================================================================
# Step 3: Create the merchant
# ============================================================================
Logger.info("Creating merchant...")

merchant_attrs = %{
  business_name: "Kofi's Electronics Hub",
  business_type: :retail,
  owner_id: owner.id,
  owner_phone: owner.phone,
  owner_email: "kofi@electronics.gh",
  settlement_phone: owner.phone
}

merchant =
  %Merchant{}
  |> Merchant.create_changeset(merchant_attrs)
  |> Ecto.Changeset.put_change(:settlement_account_id, settlement_account.id)
  |> Ecto.Changeset.put_change(:status, :active)
  |> Ecto.Changeset.put_change(:verified_at, DateTime.utc_now() |> DateTime.truncate(:second))
  |> Repo.insert!()

Logger.info("  ✓ Merchant: #{merchant.business_name} (#{merchant.merchant_code})")

# ============================================================================
# Step 4: Create a location
# ============================================================================
Logger.info("Creating location...")

location =
  %Location{}
  |> Location.changeset(%{
    name: "Main Store - Accra Mall",
    address: "Shop 45, Accra Mall",
    city: "Accra",
    region: "Greater Accra",
    latitude: Decimal.new("5.6037"),
    longitude: Decimal.new("-0.1870"),
    merchant_id: merchant.id
  })
  |> Repo.insert!()

Logger.info("  ✓ Location: #{location.name}")

# ============================================================================
# Step 5: Create a terminal
# ============================================================================
Logger.info("Creating terminal...")

terminal =
  %Terminal{}
  |> Terminal.create_changeset(location, %{
    name: "Counter 1",
    terminal_type: :static_qr
  })
  |> Repo.insert!()

Logger.info("  ✓ Terminal: #{terminal.name} (#{terminal.terminal_id})")

# ============================================================================
# Step 6: Create test payments
# ============================================================================
Logger.info("Creating test payments...")

# Ghana phone numbers for test customers
customer_phones = [
  "+233244111111",
  "+233244222222",
  "+233244333333",
  "+233244444444",
  "+233244555555",
  "+233244666666",
  "+233244777777",
  "+233244888888",
  "+233244999999",
  "+233244101010"
]

# Create payments from today with varying amounts
payments = [
  # Completed payments (will show in stats)
  %{amount: 50_00, status: :completed, minutes_ago: 5},
  %{amount: 125_00, status: :completed, minutes_ago: 12},
  %{amount: 89_99, status: :completed, minutes_ago: 25},
  %{amount: 200_00, status: :completed, minutes_ago: 45},
  %{amount: 75_50, status: :completed, minutes_ago: 60},
  %{amount: 450_00, status: :completed, minutes_ago: 90},
  %{amount: 35_00, status: :completed, minutes_ago: 120},
  %{amount: 180_25, status: :completed, minutes_ago: 180},
  # Pending payment (recent, waiting for confirmation)
  %{amount: 150_00, status: :pending, minutes_ago: 2},
  # Failed payment
  %{amount: 500_00, status: :failed, minutes_ago: 30}
]

Enum.with_index(payments)
|> Enum.each(fn {payment_data, index} ->
  # merchant_payments uses utc_datetime_usec, so keep microseconds
  inserted_at =
    DateTime.utc_now()
    |> DateTime.add(-payment_data.minutes_ago * 60, :second)

  reference = "PAY#{:crypto.strong_rand_bytes(8) |> Base.encode16()}"
  customer_phone = Enum.at(customer_phones, rem(index, length(customer_phones)))

  payment_attrs = %{
    merchant_id: merchant.id,
    terminal_id: terminal.id,
    customer_phone: customer_phone,
    amount: payment_data.amount,
    currency: "GHS",
    reference: reference,
    status: payment_data.status
  }

  payment =
    %MerchantPayment{}
    |> MerchantPayment.changeset(payment_attrs)
    |> Ecto.Changeset.put_change(:inserted_at, inserted_at)
    |> Ecto.Changeset.put_change(:updated_at, inserted_at)
    |> Repo.insert!()

  # Set completed_at or failed_at based on status
  case payment_data.status do
    :completed ->
      payment
      |> Ecto.Changeset.change(completed_at: inserted_at)
      |> Repo.update!()

    :failed ->
      payment
      |> Ecto.Changeset.change(
        failed_at: inserted_at,
        error_message: "Insufficient funds"
      )
      |> Repo.update!()

    _ ->
      :ok
  end

  amount_ghs = payment_data.amount / 100
  Logger.info("  ✓ Payment: GHS #{:erlang.float_to_binary(amount_ghs, decimals: 2)} - #{payment_data.status}")
end)

# ============================================================================
# Summary
# ============================================================================
stats = MerchantConsole.get_merchant_stats(merchant.id)

Logger.info("""

🎉 Dashboard test data created successfully!

📊 Summary:
   • Merchant: #{merchant.business_name}
   • Merchant Code: #{merchant.merchant_code}
   • Merchant ID: #{merchant.id}
   • Terminal: #{terminal.terminal_id}

📈 Today's Stats:
   • Total Sales: GHS #{(stats.total_today / 100) |> :erlang.float_to_binary(decimals: 2)}
   • Transactions: #{stats.transaction_count_today}
   • Average: GHS #{(stats.average_transaction / 100) |> :erlang.float_to_binary(decimals: 2)}

💰 Settlement Balance: GHS #{(settlement_account.balance / 100) |> :erlang.float_to_binary(decimals: 2)}

🔑 Login Credentials:
   • Phone: #{owner.phone}
   • PIN: 1234

📱 Dashboard URL (copy merchant_id for testing):
   http://localhost:4000/merchant/dashboard

   Set this in your session to test:
   merchant_id: "#{merchant.id}"
""")
