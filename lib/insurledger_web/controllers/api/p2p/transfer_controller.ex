defmodule InsurLedgerWeb.Api.P2P.TransferController do
  @moduledoc """
  API controller for P2P transfer history.
  """
  use InsurLedgerWeb, :controller

  alias InsurLedger.P2P

  action_fallback InsurLedgerWeb.FallbackController

  @doc """
  GET /api/p2p/transfers

  Lists completed transfers for the current user.

  ## Query Parameters

  - `limit` - Maximum number of transfers (default: 50, max: 100)
  - `offset` - Pagination offset (default: 0)
  - `direction` - Filter by direction: "sent", "received", or "all" (default: "all")
  """
  def index(conn, params) do
    user_id = conn.assigns.current_user_id

    opts = [
      limit: parse_limit(params["limit"], 50),
      offset: parse_offset(params["offset"], 0),
      direction: parse_direction(params["direction"])
    ]

    transfers = P2P.list_transfers(user_id, opts)

    conn
    |> put_status(:ok)
    |> render(:index, transfers: transfers)
  end

  # Helpers

  defp parse_limit(nil, default), do: default
  defp parse_limit(limit, default) when is_binary(limit) do
    case Integer.parse(limit) do
      {n, _} when n > 0 and n <= 100 -> n
      _ -> default
    end
  end
  defp parse_limit(limit, _default) when is_integer(limit) and limit > 0 and limit <= 100, do: limit
  defp parse_limit(_, default), do: default

  defp parse_offset(nil, default), do: default
  defp parse_offset(offset, default) when is_binary(offset) do
    case Integer.parse(offset) do
      {n, _} when n >= 0 -> n
      _ -> default
    end
  end
  defp parse_offset(offset, _default) when is_integer(offset) and offset >= 0, do: offset
  defp parse_offset(_, default), do: default

  defp parse_direction("sent"), do: :sent
  defp parse_direction("received"), do: :received
  defp parse_direction(_), do: :all
end
