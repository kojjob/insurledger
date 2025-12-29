defmodule InsurLedgerWeb.Api.Customer.BalanceController do
  @moduledoc """
  Handles customer balance and transaction history.

  Provides endpoints for:
  - Viewing current wallet balance
  - Viewing transaction history with filtering

  All endpoints require customer authentication.
  """

  use InsurLedgerWeb, :controller

  alias InsurLedger.Ledger

  action_fallback InsurLedgerWeb.FallbackController

  @doc """
  Returns the current wallet balance for the authenticated customer.

  ## Request
      GET /api/customer/balance

  ## Response (200)
      {
        "success": true,
        "data": {
          "balance": 150000,
          "formatted_balance": "GHS 1,500.00",
          "currency": "GHS",
          "as_of": "2024-01-01T12:00:00Z"
        }
      }
  """
  def show(conn, _params) do
    customer = conn.assigns.current_user

    balance = Ledger.get_balance(customer.id)

    conn
    |> put_status(:ok)
    |> json(%{
      success: true,
      data: %{
        balance: balance,
        formatted_balance: format_currency(balance),
        currency: "GHS",
        as_of: DateTime.utc_now() |> DateTime.truncate(:second)
      }
    })
  end

  @doc """
  Lists transaction history for the authenticated customer.

  ## Request
      GET /api/customer/balance/history
      GET /api/customer/balance/history?limit=20&offset=0

  ## Query Parameters
  - `limit` - Number of transactions to return (default: 50, max: 100)
  - `offset` - Number of transactions to skip (default: 0)
  - `start_date` - Filter transactions from this date (ISO8601)
  - `end_date` - Filter transactions until this date (ISO8601)

  ## Response (200)
      {
        "success": true,
        "data": [
          {
            "id": "uuid",
            "type": "credit",
            "amount": 5000,
            "description": "Initial deposit",
            "balance_after": 5000,
            "created_at": "2024-01-01T12:01:30Z"
          }
        ],
        "pagination": {
          "limit": 20,
          "offset": 0,
          "total": 156
        }
      }
  """
  def history(conn, params) do
    customer = conn.assigns.current_user

    opts =
      []
      |> maybe_add_limit(params["limit"])
      |> maybe_add_offset(params["offset"])
      |> maybe_add_date_range(params["start_date"], params["end_date"])

    transactions = Ledger.list_transactions(customer.id, opts)
    total = Ledger.count_transactions(customer.id, opts)

    limit = Keyword.get(opts, :limit, 50)
    offset = Keyword.get(opts, :offset, 0)

    formatted_transactions = Enum.map(transactions, &format_transaction/1)

    # When pagination params are provided, include pagination in response
    if params["limit"] || params["offset"] do
      conn
      |> put_status(:ok)
      |> json(%{
        success: true,
        data: formatted_transactions,
        pagination: %{
          limit: limit,
          offset: offset,
          total: total
        }
      })
    else
      conn
      |> put_status(:ok)
      |> json(%{
        success: true,
        data: formatted_transactions
      })
    end
  end

  # ===========================================
  # Private Helpers
  # ===========================================

  defp format_currency(amount) when is_integer(amount) do
    cedis = amount / 100
    formatted = :erlang.float_to_binary(cedis, decimals: 2)

    # Add thousand separators
    [integer_part, decimal_part] = String.split(formatted, ".")

    formatted_integer =
      integer_part
      |> String.graphemes()
      |> Enum.reverse()
      |> Enum.chunk_every(3)
      |> Enum.join(",")
      |> String.reverse()

    "GHS #{formatted_integer}.#{decimal_part}"
  end

  defp format_currency(_), do: "GHS 0.00"

  defp format_transaction(entry) do
    # Display absolute amount - the type field indicates credit/debit direction
    display_amount = abs(entry.amount)

    %{
      id: entry.id,
      type: entry.type,
      amount: display_amount,
      formatted_amount: format_currency(display_amount),
      description: entry.description,
      balance_after: entry.balance_after,
      created_at: entry.inserted_at
    }
  end

  defp maybe_add_limit(opts, nil), do: opts
  defp maybe_add_limit(opts, limit) when is_binary(limit) do
    case Integer.parse(limit) do
      {n, ""} when n > 0 and n <= 100 -> Keyword.put(opts, :limit, n)
      _ -> opts
    end
  end
  defp maybe_add_limit(opts, limit) when is_integer(limit) and limit > 0 and limit <= 100 do
    Keyword.put(opts, :limit, limit)
  end
  defp maybe_add_limit(opts, _), do: opts

  defp maybe_add_offset(opts, nil), do: opts
  defp maybe_add_offset(opts, offset) when is_binary(offset) do
    case Integer.parse(offset) do
      {n, ""} when n >= 0 -> Keyword.put(opts, :offset, n)
      _ -> opts
    end
  end
  defp maybe_add_offset(opts, offset) when is_integer(offset) and offset >= 0 do
    Keyword.put(opts, :offset, offset)
  end
  defp maybe_add_offset(opts, _), do: opts

  defp maybe_add_date_range(opts, nil, nil), do: opts
  defp maybe_add_date_range(opts, from, to) do
    opts
    |> maybe_add_from_date(from)
    |> maybe_add_to_date(to)
  end

  defp maybe_add_from_date(opts, nil), do: opts
  defp maybe_add_from_date(opts, from) when is_binary(from) do
    cond do
      # Try DateTime first
      match?({:ok, _, _}, DateTime.from_iso8601(from)) ->
        {:ok, datetime, _} = DateTime.from_iso8601(from)
        Keyword.put(opts, :from, datetime)

      # Try Date (converts to start of day)
      match?({:ok, _}, Date.from_iso8601(from)) ->
        {:ok, date} = Date.from_iso8601(from)
        datetime = DateTime.new!(date, ~T[00:00:00], "Etc/UTC")
        Keyword.put(opts, :from, datetime)

      true ->
        opts
    end
  end

  defp maybe_add_to_date(opts, nil), do: opts
  defp maybe_add_to_date(opts, to) when is_binary(to) do
    cond do
      # Try DateTime first
      match?({:ok, _, _}, DateTime.from_iso8601(to)) ->
        {:ok, datetime, _} = DateTime.from_iso8601(to)
        Keyword.put(opts, :to, datetime)

      # Try Date (converts to end of day)
      match?({:ok, _}, Date.from_iso8601(to)) ->
        {:ok, date} = Date.from_iso8601(to)
        datetime = DateTime.new!(date, ~T[23:59:59], "Etc/UTC")
        Keyword.put(opts, :to, datetime)

      true ->
        opts
    end
  end
end
