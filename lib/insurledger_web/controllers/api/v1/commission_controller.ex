defmodule InsurLedgerWeb.Api.V1.CommissionController do
  @moduledoc """
  Commission controller for the Agent Mobile API.

  Provides endpoints for:
  - Listing agent's commissions
  - Getting commission summary/statistics
  - Getting commission details

  All endpoints require authentication via the AgentAuth plug.
  """

  use InsurLedgerWeb, :controller

  alias InsurLedger.Insurance.Commissions
  alias InsurLedger.Repo

  action_fallback InsurLedgerWeb.Api.FallbackController

  @doc """
  Lists commissions for the current agent.

  ## Query Parameters

  - `status` - Filter by status (pending, credited, settled, reversed)
  - `start_date` - Filter commissions from this date (ISO8601)
  - `end_date` - Filter commissions to this date (ISO8601)
  - `limit` - Maximum number of results (default: 20, max: 100)
  - `offset` - Number of records to skip (default: 0)

  ## Response

      {
        "success": true,
        "data": {
          "commissions": [...],
          "pagination": {
            "limit": 20,
            "offset": 0,
            "total": 45
          }
        }
      }
  """
  def index(conn, params) do
    agent = conn.assigns.current_agent

    opts = [
      limit: parse_limit(params["limit"]),
      offset: parse_offset(params["offset"]),
      status: parse_commission_status(params["status"]),
      start_date: parse_date(params["start_date"]),
      end_date: parse_date(params["end_date"])
    ]

    commissions =
      Commissions.list_commissions_for_recipient(:agent, agent.id, opts)
      |> Repo.preload([policy_payment: [policy: :insurer]])

    total = Commissions.count_commissions_for_recipient(:agent, agent.id, Keyword.take(opts, [:status]))

    conn
    |> put_status(:ok)
    |> render(:index,
      commissions: commissions,
      pagination: %{
        limit: opts[:limit],
        offset: opts[:offset],
        total: total
      }
    )
  end

  @doc """
  Returns commission summary for the current agent.

  Aggregates commission totals by status for the agent.

  ## Query Parameters

  - `start_date` - Filter from date (ISO8601)
  - `end_date` - Filter to date (ISO8601)
  - `currency` - Filter by currency (GHS or NGN)

  ## Response

      {
        "success": true,
        "data": {
          "summary": {
            "pending": 50000,
            "pending_formatted": "GH₵500.00",
            "credited": 125000,
            "credited_formatted": "GH₵1,250.00",
            "settled": 850000,
            "settled_formatted": "GH₵8,500.00",
            "reversed": 0,
            "reversed_formatted": "GH₵0.00",
            "total_earned": 975000,
            "total_earned_formatted": "GH₵9,750.00",
            "available_for_settlement": 125000,
            "available_for_settlement_formatted": "GH₵1,250.00"
          },
          "period": {
            "start_date": "2024-01-01",
            "end_date": "2024-01-31"
          }
        }
      }
  """
  def summary(conn, params) do
    agent = conn.assigns.current_agent

    opts =
      [
        start_date: parse_date(params["start_date"]),
        end_date: parse_date(params["end_date"]),
        currency: parse_currency(params["currency"])
      ]
      |> Enum.reject(fn {_, v} -> is_nil(v) end)

    totals = Commissions.get_commission_totals(:agent, agent.id, opts)

    # Determine the period for the response
    period = %{
      start_date: Keyword.get(opts, :start_date),
      end_date: Keyword.get(opts, :end_date)
    }

    currency = Keyword.get(opts, :currency, "GHS")

    conn
    |> put_status(:ok)
    |> render(:summary,
      summary: totals,
      period: period,
      currency: currency
    )
  end

  @doc """
  Returns commission details for a specific commission.

  The commission must belong to the current agent.

  ## Response

      {
        "success": true,
        "data": {
          "commission": { ... }
        }
      }
  """
  def show(conn, %{"id" => id}) do
    agent = conn.assigns.current_agent

    with {:ok, commission} <- get_agent_commission(agent, id) do
      commission = Repo.preload(commission, [policy_payment: [policy: [:insurer, :broker]]])

      conn
      |> put_status(:ok)
      |> render(:show, commission: commission)
    end
  end

  @doc """
  Returns commission trend data for the agent.

  Shows earnings over time for visualization.

  ## Query Parameters

  - `start_date` - Required. Start of period (ISO8601)
  - `end_date` - Required. End of period (ISO8601)
  - `granularity` - day, week, or month (default: day)

  ## Response

      {
        "success": true,
        "data": {
          "trend": [
            {"date": "2024-01-01", "amount": 25000, "count": 5},
            {"date": "2024-01-02", "amount": 35000, "count": 8}
          ]
        }
      }
  """
  def trend(conn, params) do
    agent = conn.assigns.current_agent

    with {:ok, start_date} <- require_date(params["start_date"]),
         {:ok, end_date} <- require_date(params["end_date"]) do
      granularity = parse_granularity(params["granularity"])

      trend_data = Commissions.get_commission_trend(:agent, agent.id,
        start_date: start_date,
        end_date: end_date,
        granularity: granularity
      )

      conn
      |> put_status(:ok)
      |> render(:trend,
        trend: trend_data,
        period: %{start_date: start_date, end_date: end_date},
        granularity: granularity
      )
    end
  end

  # =============================================================================
  # Private Helpers
  # =============================================================================

  defp get_agent_commission(agent, commission_id) do
    case Commissions.get_commission(commission_id) do
      nil ->
        {:error, :not_found}

      commission ->
        if commission.recipient_type == :agent && commission.recipient_id == agent.id do
          {:ok, commission}
        else
          {:error, :not_found}
        end
    end
  end

  defp parse_limit(nil), do: 20
  defp parse_limit(limit) when is_binary(limit) do
    case Integer.parse(limit) do
      {n, _} when n > 0 and n <= 100 -> n
      {n, _} when n > 100 -> 100
      _ -> 20
    end
  end
  defp parse_limit(_), do: 20

  defp parse_offset(nil), do: 0
  defp parse_offset(offset) when is_binary(offset) do
    case Integer.parse(offset) do
      {n, _} when n >= 0 -> n
      _ -> 0
    end
  end
  defp parse_offset(_), do: 0

  defp parse_commission_status(nil), do: nil
  defp parse_commission_status(status) when is_binary(status) do
    case status do
      "pending" -> :pending
      "credited" -> :credited
      "settled" -> :settled
      "reversed" -> :reversed
      _ -> nil
    end
  end
  defp parse_commission_status(_), do: nil

  defp parse_date(nil), do: nil
  defp parse_date(date_str) when is_binary(date_str) do
    case Date.from_iso8601(date_str) do
      {:ok, date} -> date
      {:error, _} ->
        # Try parsing as datetime
        case DateTime.from_iso8601(date_str) do
          {:ok, dt, _} -> DateTime.to_date(dt)
          {:error, _} -> nil
        end
    end
  end
  defp parse_date(_), do: nil

  defp require_date(nil), do: {:error, :bad_request, "Date parameter is required"}
  defp require_date(date_str) when is_binary(date_str) do
    case parse_date(date_str) do
      nil -> {:error, :bad_request, "Invalid date format. Use ISO8601 format (YYYY-MM-DD)"}
      date -> {:ok, date}
    end
  end

  defp parse_currency(nil), do: nil
  defp parse_currency(currency) when is_binary(currency) do
    upcase = String.upcase(currency)
    if upcase in ["GHS", "NGN"], do: upcase, else: nil
  end
  defp parse_currency(_), do: nil

  defp parse_granularity(nil), do: :day
  defp parse_granularity("week"), do: :week
  defp parse_granularity("month"), do: :month
  defp parse_granularity(_), do: :day
end
