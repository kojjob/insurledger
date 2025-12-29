defmodule InsurLedger.PaymentOrchestrator.FeeCalculator do
  @moduledoc """
  Calculates fees for payment transactions.

  ## Fee Structure

  ### Domestic Payments (GhIPSS)
  - Platform fee: Tiered based on amount
    - Up to 500 GHS: 1%
    - 501 - 5,000 GHS: 0.75%
    - Over 5,000 GHS: 0.5%
  - Network fee: Fixed 50 pesewas

  ### Cross-border Payments (PAPSS)
  - Platform fee: Same tiered structure as domestic
  - FX margin: 1.5% (built into exchange rate)
  - PAPSS fee: Fixed 2 GHS (200 pesewas)

  ## Minimum Fees
  - Domestic: 10 pesewas minimum
  - Cross-border: 100 pesewas minimum
  """

  @doc """
  Calculates fees for a payment intent.

  ## Parameters
  - `intent` - Payment intent map with `:type` and `:amount`

  ## Returns
  - `{:ok, fees}` - Fee breakdown
  """
  def calculate(%{type: :domestic, amount: amount}) do
    platform_fee = calculate_platform_fee(amount)
    network_fee = 50  # Fixed 50 pesewas

    total_fee = max(platform_fee + network_fee, 10)  # Minimum 10 pesewas

    {:ok, %{
      platform_fee: platform_fee,
      network_fee: network_fee,
      total_fee: total_fee,
      total_amount: amount + total_fee
    }}
  end

  def calculate(%{type: :cross_border, amount: amount} = intent) do
    platform_fee = calculate_platform_fee(amount)
    fx_margin = round(amount * 0.015)  # 1.5%
    papss_fee = 200  # Fixed 2 GHS (200 pesewas)

    total_fee = max(platform_fee + fx_margin + papss_fee, 100)  # Minimum 100 pesewas

    {:ok, %{
      platform_fee: platform_fee,
      fx_margin: fx_margin,
      papss_fee: papss_fee,
      total_fee: total_fee,
      total_amount: amount + total_fee,
      destination_country: Map.get(intent, :destination_country)
    }}
  end

  def calculate(_), do: {:error, :invalid_intent}

  @doc """
  Gets the fee tier for a given amount.
  """
  def get_tier(amount) when amount <= 500_00, do: :tier_1
  def get_tier(amount) when amount <= 5_000_00, do: :tier_2
  def get_tier(_), do: :tier_3

  @doc """
  Gets the platform fee rate for a tier.
  """
  def tier_rate(:tier_1), do: 0.01    # 1%
  def tier_rate(:tier_2), do: 0.0075  # 0.75%
  def tier_rate(:tier_3), do: 0.005   # 0.5%

  # Private functions

  defp calculate_platform_fee(amount) do
    tier = get_tier(amount)
    rate = tier_rate(tier)
    round(amount * rate)
  end
end
