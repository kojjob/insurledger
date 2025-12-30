defmodule InsurLedgerWeb.Api.V1.DashboardJSON do
  @moduledoc """
  JSON rendering for Dashboard API responses.
  """

  alias InsurLedger.Insurance.Agent

  @doc """
  Renders the dashboard index view with all aggregated data.
  """
  def render("index.json", %{
        agent: agent,
        stats: stats,
        balance: balance,
        recent_policies: recent_policies,
        recent_commissions: recent_commissions
      }) do
    %{
      success: true,
      data: %{
        agent: render_agent_summary(agent),
        stats: render_stats(stats),
        balance: balance,
        balance_formatted: format_currency(balance, agent),
        recent_policies: Enum.map(recent_policies, &render_policy_summary/1),
        recent_commissions: Enum.map(recent_commissions, &render_commission_summary/1)
      }
    }
  end

  # =============================================================================
  # Private Helpers
  # =============================================================================

  defp render_agent_summary(%Agent{} = agent) do
    %{
      id: agent.id,
      agent_code: agent.agent_code,
      full_name: "#{agent.first_name} #{agent.last_name}",
      status: agent.status,
      kyc_status: agent.kyc_status,
      can_sell_policies: agent.status == :active,
      broker_name: get_broker_name(agent)
    }
  end

  defp render_stats(stats) do
    %{
      policies_count: stats.policies_count,
      active_policies_count: stats.active_policies_count,
      pending_commission: stats.pending_commission,
      total_earned: stats.total_earned
    }
  end

  defp render_policy_summary(policy) do
    %{
      id: policy.id,
      policy_number: policy.policy_number,
      policy_type: policy.policy_type,
      status: policy.status,
      customer_name: policy.customer_name,
      premium_amount: policy.premium_amount,
      premium_formatted: format_currency(policy.premium_amount, policy.currency),
      currency: policy.currency,
      inserted_at: policy.inserted_at
    }
  end

  defp render_commission_summary(commission) do
    %{
      id: commission.id,
      amount: commission.amount,
      amount_formatted: format_currency(commission.amount, commission.currency),
      currency: commission.currency,
      rate: commission.rate,
      status: commission.status,
      policy_number: get_policy_number(commission),
      inserted_at: commission.inserted_at
    }
  end

  defp get_broker_name(%{broker: %{business_name: name}}) when is_binary(name), do: name
  defp get_broker_name(_), do: nil

  defp get_policy_number(%{policy_payment: %{policy: %{policy_number: num}}}) when is_binary(num), do: num
  defp get_policy_number(_), do: nil

  defp format_currency(amount, currency) when is_binary(currency) do
    format_currency(amount, %{currency: currency})
  end

  defp format_currency(amount, %{currency: "NGN"}) when is_integer(amount) do
    format_naira(amount)
  end

  defp format_currency(amount, _) when is_integer(amount) do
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
