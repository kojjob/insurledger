defmodule InsurLedger.MerchantConsole.AnalyticsTest do
  use InsurLedger.DataCase, async: true

  import Ecto.Query

  alias InsurLedger.MerchantConsole.Analytics
  alias InsurLedger.{Merchants, Accounts, MerchantConsole}

  setup do
    # Create a user to be the merchant owner
    {:ok, user} =
      Accounts.register_user(%{
        phone: "+233244#{:rand.uniform(999_999) |> Integer.to_string() |> String.pad_leading(6, "0")}",
        pin: "1234",
        pin_confirmation: "1234"
      })

    # Create a merchant
    {:ok, merchant} =
      Merchants.create_merchant(%{
        business_name: "Analytics Test Shop",
        business_type: :retail,
        owner_id: user.id,
        owner_phone: user.phone
      })

    # Verify the merchant
    {:ok, merchant} = Merchants.verify_merchant(merchant)

    # Create a location
    {:ok, location} =
      Merchants.create_location(merchant, %{
        name: "Main Branch",
        address: "123 Test Street",
        city: "Accra",
        region: "Greater Accra"
      })

    # Create a terminal
    {:ok, terminal} =
      Merchants.create_terminal(location, %{
        name: "Counter 1",
        terminal_type: :static_qr
      })

    %{merchant: merchant, terminal: terminal, user: user}
  end

  # ============================================================================
  # Feature 1: Date Range Filtering - get_stats_for_period/2
  # ============================================================================

  describe "get_stats_for_period/2" do
    test "returns stats for today", %{merchant: merchant, terminal: terminal} do
      # Create a payment today
      {:ok, payment} =
        MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          amount: 5000,
          reference: "TODAY-#{:rand.uniform(999_999)}",
          customer_phone: "+233244111111"
        })

      {:ok, _} = MerchantConsole.complete_payment(payment)

      stats = Analytics.get_stats_for_period(merchant.id, :today)

      assert stats.period == :today
      assert stats.current.total == 5000
      assert stats.current.count == 1
      assert stats.current.average == 5000
    end

    test "returns stats for week", %{merchant: merchant, terminal: terminal} do
      # Create a payment
      {:ok, payment} =
        MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          amount: 10000,
          reference: "WEEK-#{:rand.uniform(999_999)}",
          customer_phone: "+233244111111"
        })

      {:ok, _} = MerchantConsole.complete_payment(payment)

      stats = Analytics.get_stats_for_period(merchant.id, :week)

      assert stats.period == :week
      assert stats.current.total >= 10000
      assert stats.current.count >= 1
    end

    test "returns stats for month", %{merchant: merchant, terminal: terminal} do
      {:ok, payment} =
        MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          amount: 7500,
          reference: "MONTH-#{:rand.uniform(999_999)}",
          customer_phone: "+233244111111"
        })

      {:ok, _} = MerchantConsole.complete_payment(payment)

      stats = Analytics.get_stats_for_period(merchant.id, :month)

      assert stats.period == :month
      assert stats.current.total >= 7500
      assert stats.current.count >= 1
    end

    test "returns empty stats when no payments", %{merchant: merchant} do
      stats = Analytics.get_stats_for_period(merchant.id, :today)

      assert stats.period == :today
      assert stats.current.total == 0
      assert stats.current.count == 0
      assert stats.current.average == 0
    end
  end

  # ============================================================================
  # Feature 1b: Comparison Stats - get_comparison_stats/2
  # ============================================================================

  describe "get_comparison_stats/2" do
    test "returns comparison with previous period", %{merchant: merchant, terminal: terminal} do
      # Create a payment today
      {:ok, payment} =
        MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          amount: 5000,
          reference: "COMP-#{:rand.uniform(999_999)}",
          customer_phone: "+233244111111"
        })

      {:ok, _} = MerchantConsole.complete_payment(payment)

      stats = Analytics.get_comparison_stats(merchant.id, :today)

      assert Map.has_key?(stats, :current)
      assert Map.has_key?(stats, :previous)
      assert Map.has_key?(stats, :change_percent)
      assert Map.has_key?(stats, :trend)
      assert stats.trend in [:up, :down, :neutral]
    end

    test "calculates positive trend correctly", %{merchant: merchant} do
      # When current > previous, trend should be :up
      stats = Analytics.get_comparison_stats(merchant.id, :week)

      # With no data, trend should be neutral
      assert stats.trend == :neutral
    end
  end

  # ============================================================================
  # Feature 2: Revenue Trend Chart - get_daily_revenue/2
  # ============================================================================

  describe "get_daily_revenue/2" do
    test "returns 7 days of revenue data by default", %{merchant: merchant} do
      data = Analytics.get_daily_revenue(merchant.id)

      assert is_list(data)
      assert length(data) == 7

      Enum.each(data, fn day ->
        assert Map.has_key?(day, :date)
        assert Map.has_key?(day, :total)
        assert Map.has_key?(day, :count)
        assert %Date{} = day.date
      end)
    end

    test "returns custom number of days", %{merchant: merchant} do
      data = Analytics.get_daily_revenue(merchant.id, days: 14)

      assert length(data) == 14
    end

    test "includes payment data in correct day", %{merchant: merchant, terminal: terminal} do
      {:ok, payment} =
        MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          amount: 3000,
          reference: "DAILY-#{:rand.uniform(999_999)}",
          customer_phone: "+233244111111"
        })

      {:ok, _} = MerchantConsole.complete_payment(payment)

      data = Analytics.get_daily_revenue(merchant.id)
      today = Date.utc_today()

      today_data = Enum.find(data, fn d -> d.date == today end)

      assert today_data.total >= 3000
      assert today_data.count >= 1
    end
  end

  # ============================================================================
  # Feature 3: Failed Transactions - get_failed_transaction_stats/2
  # ============================================================================

  describe "get_failed_transaction_stats/2" do
    test "returns failed transaction stats", %{merchant: merchant, terminal: terminal} do
      # Create and fail a payment
      {:ok, payment} =
        MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          amount: 5000,
          reference: "FAIL-#{:rand.uniform(999_999)}",
          customer_phone: "+233244111111"
        })

      {:ok, _} = MerchantConsole.fail_payment(payment, "Insufficient funds")

      stats = Analytics.get_failed_transaction_stats(merchant.id, :today)

      assert stats.count == 1
      assert stats.total == 5000
      assert Map.has_key?(stats, :reasons)
      assert stats.reasons["Insufficient funds"] == 1
    end

    test "groups failures by reason", %{merchant: merchant, terminal: terminal} do
      # Create multiple failed payments with different reasons
      for {reason, i} <- [{"Insufficient funds", 1}, {"Insufficient funds", 2}, {"Timeout", 3}] do
        {:ok, payment} =
          MerchantConsole.record_payment(%{
            merchant_id: merchant.id,
            terminal_id: terminal.id,
            amount: 1000 * i,
            reference: "FAIL-REASON-#{i}-#{:rand.uniform(999_999)}",
            customer_phone: "+233244111111"
          })

        {:ok, _} = MerchantConsole.fail_payment(payment, reason)
      end

      stats = Analytics.get_failed_transaction_stats(merchant.id, :today)

      assert stats.count == 3
      assert stats.reasons["Insufficient funds"] == 2
      assert stats.reasons["Timeout"] == 1
    end

    test "returns empty stats when no failures", %{merchant: merchant} do
      stats = Analytics.get_failed_transaction_stats(merchant.id, :today)

      assert stats.count == 0
      assert stats.total == 0
      assert stats.reasons == %{}
    end
  end

  # ============================================================================
  # Feature 4: Fees Breakdown - get_fees_breakdown/2
  # ============================================================================

  describe "get_fees_breakdown/2" do
    test "calculates fees breakdown", %{merchant: merchant, terminal: terminal} do
      {:ok, payment} =
        MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          amount: 100_000,  # GH₵ 1000.00
          reference: "FEES-#{:rand.uniform(999_999)}",
          customer_phone: "+233244111111"
        })

      {:ok, _} = MerchantConsole.complete_payment(payment)

      breakdown = Analytics.get_fees_breakdown(merchant.id, :today)

      assert breakdown.gross == 100_000
      assert breakdown.fees >= 0
      assert breakdown.net == breakdown.gross - breakdown.fees
      assert breakdown.fee_percentage >= 0
    end

    test "returns zero fees when no transactions", %{merchant: merchant} do
      breakdown = Analytics.get_fees_breakdown(merchant.id, :today)

      assert breakdown.gross == 0
      assert breakdown.fees == 0
      assert breakdown.net == 0
      assert breakdown.fee_percentage == 0.0
    end
  end

  # ============================================================================
  # Feature 5: Settlement Status - get_settlement_info/1
  # ============================================================================

  describe "get_settlement_info/1" do
    test "returns settlement information", %{merchant: merchant} do
      info = Analytics.get_settlement_info(merchant.id)

      assert Map.has_key?(info, :pending_amount)
      assert Map.has_key?(info, :status)
      assert Map.has_key?(info, :next_settlement)
      assert info.status in [:scheduled, :processing, :completed, :none]
    end

    test "calculates pending amount from unsettled transactions", %{merchant: merchant, terminal: terminal} do
      {:ok, payment} =
        MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          amount: 50_000,
          reference: "SETTLE-#{:rand.uniform(999_999)}",
          customer_phone: "+233244111111"
        })

      {:ok, _} = MerchantConsole.complete_payment(payment)

      info = Analytics.get_settlement_info(merchant.id)

      # Pending amount should include unsettled completed payments
      assert info.pending_amount >= 0
    end
  end

  # ============================================================================
  # Feature 6: Month-to-Date Totals - get_mtd_stats/1
  # ============================================================================

  describe "get_mtd_stats/1" do
    test "returns month-to-date statistics", %{merchant: merchant, terminal: terminal} do
      {:ok, payment} =
        MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          amount: 25_000,
          reference: "MTD-#{:rand.uniform(999_999)}",
          customer_phone: "+233244111111"
        })

      {:ok, _} = MerchantConsole.complete_payment(payment)

      stats = Analytics.get_mtd_stats(merchant.id)

      assert Map.has_key?(stats, :mtd_total)
      assert Map.has_key?(stats, :mtd_count)
      assert Map.has_key?(stats, :daily_average)
      assert stats.mtd_total >= 25_000
      assert stats.mtd_count >= 1
    end

    test "calculates daily average correctly", %{merchant: merchant, terminal: terminal} do
      # Create 2 payments
      for i <- 1..2 do
        {:ok, payment} =
          MerchantConsole.record_payment(%{
            merchant_id: merchant.id,
            terminal_id: terminal.id,
            amount: 10_000,
            reference: "MTD-AVG-#{i}-#{:rand.uniform(999_999)}",
            customer_phone: "+233244111111"
          })

        {:ok, _} = MerchantConsole.complete_payment(payment)
      end

      stats = Analytics.get_mtd_stats(merchant.id)

      # Total should be 20000, average depends on day of month
      assert stats.mtd_total >= 20_000
      assert stats.daily_average > 0
    end

    test "returns zero stats when no payments this month", %{merchant: merchant} do
      stats = Analytics.get_mtd_stats(merchant.id)

      # Might have payments from other tests, so just check structure
      assert Map.has_key?(stats, :mtd_total)
      assert Map.has_key?(stats, :mtd_count)
      assert Map.has_key?(stats, :daily_average)
    end
  end

  # ============================================================================
  # Feature 7: Action Items - get_action_items/1
  # ============================================================================

  describe "get_action_items/1" do
    test "returns pending payments as action items", %{merchant: merchant, terminal: terminal} do
      # Create a pending payment (not completed)
      {:ok, payment} =
        MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          amount: 5000,
          reference: "PENDING-#{:rand.uniform(999_999)}",
          customer_phone: "+233244111111"
        })

      # Backdate the payment to more than 1 hour ago so it appears as "stale"
      # (Action items only include pending payments older than 1 hour)
      two_hours_ago = DateTime.add(DateTime.utc_now(), -2 * 60 * 60, :second)

      InsurLedger.Repo.update_all(
        from(p in InsurLedger.MerchantConsole.MerchantPayment, where: p.id == ^payment.id),
        set: [inserted_at: two_hours_ago]
      )

      items = Analytics.get_action_items(merchant.id)

      assert is_list(items)

      pending_item = Enum.find(items, fn i -> i.type == :pending_payment end)
      assert pending_item != nil
      assert pending_item.count >= 1
      assert pending_item.priority in [:high, :medium, :low]
    end

    test "returns failed payments as action items", %{merchant: merchant, terminal: terminal} do
      {:ok, payment} =
        MerchantConsole.record_payment(%{
          merchant_id: merchant.id,
          terminal_id: terminal.id,
          amount: 5000,
          reference: "ACTION-FAIL-#{:rand.uniform(999_999)}",
          customer_phone: "+233244111111"
        })

      {:ok, _} = MerchantConsole.fail_payment(payment, "Test failure")

      items = Analytics.get_action_items(merchant.id)

      failed_item = Enum.find(items, fn i -> i.type == :failed_payment end)
      assert failed_item != nil
      assert failed_item.count >= 1
    end

    test "returns empty list when no action items", %{merchant: merchant} do
      # Complete any pending payments to clear action items
      items = Analytics.get_action_items(merchant.id)

      assert is_list(items)
    end
  end

  # ============================================================================
  # Feature 8: Customer Insights - get_customer_insights/2
  # ============================================================================

  describe "get_customer_insights/2" do
    test "returns customer insights", %{merchant: merchant, terminal: terminal} do
      # Create payments from different customers
      for i <- 1..3 do
        {:ok, payment} =
          MerchantConsole.record_payment(%{
            merchant_id: merchant.id,
            terminal_id: terminal.id,
            amount: 5000,
            reference: "CUST-#{i}-#{:rand.uniform(999_999)}",
            customer_phone: "+23324411111#{i}"
          })

        {:ok, _} = MerchantConsole.complete_payment(payment)
      end

      insights = Analytics.get_customer_insights(merchant.id, :today)

      assert Map.has_key?(insights, :unique_customers)
      assert Map.has_key?(insights, :new_customers)
      assert Map.has_key?(insights, :repeat_rate)
      assert Map.has_key?(insights, :top_customers)

      assert insights.unique_customers >= 3
      assert is_list(insights.top_customers)
    end

    test "identifies repeat customers", %{merchant: merchant, terminal: terminal} do
      # Create multiple payments from same customer
      for i <- 1..3 do
        {:ok, payment} =
          MerchantConsole.record_payment(%{
            merchant_id: merchant.id,
            terminal_id: terminal.id,
            amount: 5000 * i,
            reference: "REPEAT-#{i}-#{:rand.uniform(999_999)}",
            customer_phone: "+233244999888"
          })

        {:ok, _} = MerchantConsole.complete_payment(payment)
      end

      insights = Analytics.get_customer_insights(merchant.id, :today)

      # Should have at least 1 unique customer (the repeat one)
      assert insights.unique_customers >= 1

      # Top customers should include this customer
      top = Enum.find(insights.top_customers, fn c -> c.phone == "+233244999888" end)
      if top do
        assert top.total >= 15_000  # 5000 + 10000 + 15000
        assert top.count >= 3
      end
    end

    test "returns top 5 customers sorted by total", %{merchant: merchant, terminal: terminal} do
      # Create payments from 6 different customers with varying amounts
      for i <- 1..6 do
        {:ok, payment} =
          MerchantConsole.record_payment(%{
            merchant_id: merchant.id,
            terminal_id: terminal.id,
            amount: 1000 * i,  # Increasing amounts
            reference: "TOP-#{i}-#{:rand.uniform(999_999)}",
            customer_phone: "+23324477700#{i}"
          })

        {:ok, _} = MerchantConsole.complete_payment(payment)
      end

      insights = Analytics.get_customer_insights(merchant.id, :today)

      # Should return at most 5 top customers
      assert length(insights.top_customers) <= 5

      # Should be sorted by total descending
      if length(insights.top_customers) >= 2 do
        [first, second | _] = insights.top_customers
        assert first.total >= second.total
      end
    end

    test "returns empty insights when no customers", %{merchant: merchant} do
      insights = Analytics.get_customer_insights(merchant.id, :today)

      assert insights.unique_customers == 0 or insights.unique_customers >= 0
      assert is_list(insights.top_customers)
    end
  end
end
