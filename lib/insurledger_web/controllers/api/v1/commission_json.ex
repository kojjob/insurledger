defmodule InsurLedgerWeb.Api.V1.CommissionJSON do
  @moduledoc """
  JSON rendering for Commission API responses.
  """

  alias InsurLedger.Insurance.Commission

  @doc """
  Renders various commission response templates.

  ## Supported templates:
  - `"index.json"` - List of commissions with pagination
  - `"summary.json"` - Commission summary statistics
  - `"show.json"` - Single commission detail
  - `"trend.json"` - Commission trend data
  """
  def render(template, assigns)

  def render("index.json", %{commissions: commissions, pagination: pagination}) do
    %{
      success: true,
      data: %{
        commissions: Enum.map(commissions, &render_commission_summary/1),
        pagination: pagination
      }
    }
  end

  def render("summary.json", %{summary: summary, period: period, currency: currency}) do
    %{
      success: true,
      data: %{
        summary: %{
          pending: summary.pending,
          pending_formatted: format_currency(summary.pending, currency),
          credited: summary.credited,
          credited_formatted: format_currency(summary.credited, currency),
          settled: summary.settled,
          settled_formatted: format_currency(summary.settled, currency),
          reversed: summary.reversed,
          reversed_formatted: format_currency(summary.reversed, currency),
          total_earned: summary.total_earned,
          total_earned_formatted: format_currency(summary.total_earned, currency),
          available_for_settlement: summary.available_for_settlement,
          available_for_settlement_formatted: format_currency(summary.available_for_settlement, currency)
        },
        period: render_period(period)
      }
    }
  end

  def render("show.json", %{commission: commission}) do
    %{
      success: true,
      data: %{
        commission: render_commission_full(commission)
      }
    }
  end

  def render("trend.json", %{trend: trend, period: period, granularity: granularity}) do
    %{
      success: true,
      data: %{
        trend: Enum.map(trend, &render_trend_point/1),
        period: render_period(period),
        granularity: granularity
      }
    }
  end

  # =============================================================================
  # Private Helpers
  # =============================================================================

  defp render_commission_summary(%Commission{} = commission) do
    %{
      id: commission.id,
      amount: commission.amount,
      amount_formatted: format_currency(commission.amount, commission.currency),
      currency: commission.currency,
      rate: format_rate(commission.rate),
      status: commission.status,
      status_display: humanize_status(commission.status),
      policy_number: get_policy_number(commission),
      policy_type: get_policy_type(commission),
      insurer_name: get_insurer_name(commission),
      inserted_at: commission.inserted_at,
      credited_at: commission.credited_at,
      settled_at: commission.settled_at
    }
  end

  defp render_commission_full(%Commission{} = commission) do
    %{
      id: commission.id,
      # Amount details
      amount: commission.amount,
      amount_formatted: format_currency(commission.amount, commission.currency),
      currency: commission.currency,
      base_amount: commission.base_amount,
      base_amount_formatted: format_currency(commission.base_amount, commission.currency),
      rate: format_rate(commission.rate),
      rate_percentage: format_rate_percentage(commission.rate),
      # Status details
      status: commission.status,
      status_display: humanize_status(commission.status),
      # Related entities
      policy: render_policy(commission),
      # Timestamps
      inserted_at: commission.inserted_at,
      credited_at: commission.credited_at,
      settled_at: commission.settled_at,
      reversed_at: commission.reversed_at,
      reversal_reason: commission.status_reason
    }
  end

  defp render_policy(commission) do
    case commission do
      %{policy_payment: %{policy: policy}} when not is_nil(policy) ->
        %{
          id: policy.id,
          policy_number: policy.policy_number,
          policy_type: policy.policy_type,
          customer_name: policy.customer_name,
          premium_amount: policy.premium_amount,
          premium_formatted: format_currency(policy.premium_amount, policy.currency),
          insurer: render_insurer(policy.insurer)
        }

      _ ->
        nil
    end
  end

  defp render_insurer(nil), do: nil

  defp render_insurer(insurer) do
    %{
      id: insurer.id,
      name: insurer.name,
      code: insurer.code
    }
  end

  defp render_trend_point(%{date: date, amount: amount, count: count}) do
    %{
      date: date,
      amount: amount || 0,
      count: count || 0
    }
  end

  defp render_period(%{start_date: start_date, end_date: end_date}) do
    %{
      start_date: start_date,
      end_date: end_date
    }
  end

  defp get_policy_number(%{policy_payment: %{policy: %{policy_number: num}}})
       when is_binary(num),
       do: num

  defp get_policy_number(_), do: nil

  defp get_policy_type(%{policy_payment: %{policy: %{policy_type: type}}})
       when not is_nil(type),
       do: type

  defp get_policy_type(_), do: nil

  defp get_insurer_name(%{policy_payment: %{policy: %{insurer: %{name: name}}}})
       when is_binary(name),
       do: name

  defp get_insurer_name(_), do: nil

  defp humanize_status(:pending), do: "Pending"
  defp humanize_status(:credited), do: "Credited"
  defp humanize_status(:settled), do: "Settled"
  defp humanize_status(:reversed), do: "Reversed"
  defp humanize_status(status), do: to_string(status) |> String.capitalize()

  defp format_rate(nil), do: nil

  defp format_rate(%Decimal{} = rate) do
    Decimal.to_string(rate)
  end

  defp format_rate(rate), do: to_string(rate)

  defp format_rate_percentage(nil), do: nil

  defp format_rate_percentage(%Decimal{} = rate) do
    "#{Decimal.to_string(rate)}%"
  end

  defp format_rate_percentage(rate), do: "#{rate}%"

  defp format_currency(nil, _), do: format_currency(0, "GHS")
  defp format_currency(amount, nil), do: format_currency(amount, "GHS")

  defp format_currency(amount, "NGN") when is_integer(amount) do
    format_naira(amount)
  end

  defp format_currency(amount, _currency) when is_integer(amount) do
    format_cedis(amount)
  end

  defp format_currency(_, _), do: "GH₵0.00"

  # Format pesewas to GH₵
  defp format_cedis(amount) do
    major = div(amount, 100)
    minor = rem(amount, 100)

    formatted =
      major
      |> Integer.to_string()
      |> add_thousand_separators()

    "GH₵#{formatted}.#{String.pad_leading(Integer.to_string(minor), 2, "0")}"
  end

  # Format kobo to ₦
  defp format_naira(amount) do
    major = div(amount, 100)
    minor = rem(amount, 100)

    formatted =
      major
      |> Integer.to_string()
      |> add_thousand_separators()

    "₦#{formatted}.#{String.pad_leading(Integer.to_string(minor), 2, "0")}"
  end

  defp add_thousand_separators(str) do
    str
    |> String.graphemes()
    |> Enum.reverse()
    |> Enum.chunk_every(3)
    |> Enum.join(",")
    |> String.reverse()
  end
end
