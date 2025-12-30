defmodule InsurLedgerWeb.Api.V1.ProfileJSON do
  @moduledoc """
  JSON rendering for Profile API responses.
  """

  alias InsurLedger.Insurance.Agent
  alias InsurLedger.Insurance.Broker

  @doc """
  Renders various profile response templates.

  ## Supported templates:
  - `"show.json"` - Agent profile view
  - `"update.json"` - Profile update response
  - `"stats.json"` - Agent statistics
  """
  def render(template, assigns)

  def render("show.json", %{agent: agent}) do
    %{
      success: true,
      data: %{
        agent: render_agent_full(agent),
        broker: render_broker(agent.broker)
      }
    }
  end

  def render("update.json", %{agent: agent, message: message}) do
    %{
      success: true,
      message: message,
      data: %{
        agent: render_agent_full(agent)
      }
    }
  end

  def render("stats.json", %{stats: stats, balance: balance}) do
    %{
      success: true,
      data: %{
        stats: %{
          policies_count: stats.policies_count,
          active_policies_count: stats.active_policies_count,
          pending_commission: stats.pending_commission,
          total_earned: stats.total_earned
        },
        balance: balance,
        balance_formatted: format_currency(balance)
      }
    }
  end

  # =============================================================================
  # Private Helpers
  # =============================================================================

  defp render_agent_full(%Agent{} = agent) do
    %{
      id: agent.id,
      agent_code: agent.agent_code,
      first_name: agent.first_name,
      last_name: agent.last_name,
      full_name: "#{agent.first_name} #{agent.last_name}",
      phone: agent.phone,
      email: agent.email,
      status: agent.status,
      status_reason: agent.status_reason,
      kyc_status: agent.kyc_status,
      commission_rate: agent.commission_rate,
      broker_id: agent.broker_id,
      can_sell_policies: agent.status == :active,
      activated_at: agent.activated_at,
      inserted_at: agent.inserted_at,
      updated_at: agent.updated_at
    }
  end

  defp render_broker(nil), do: nil

  defp render_broker(%Broker{} = broker) do
    %{
      id: broker.id,
      broker_code: broker.broker_code,
      business_name: broker.business_name,
      status: broker.status,
      contact_phone: broker.contact_phone,
      contact_email: broker.contact_email
    }
  end

  defp format_currency(amount) when is_integer(amount) do
    # Format pesewas/kobo to major currency units
    # e.g., 125000 pesewas = GH₵1,250.00
    major = div(amount, 100)
    minor = rem(amount, 100)

    formatted =
      major
      |> Integer.to_string()
      |> add_thousand_separators()

    "GH₵#{formatted}.#{String.pad_leading(Integer.to_string(minor), 2, "0")}"
  end

  defp format_currency(_), do: "GH₵0.00"

  defp add_thousand_separators(str) do
    str
    |> String.graphemes()
    |> Enum.reverse()
    |> Enum.chunk_every(3)
    |> Enum.join(",")
    |> String.reverse()
  end
end
