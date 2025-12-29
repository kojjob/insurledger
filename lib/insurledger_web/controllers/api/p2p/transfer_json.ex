defmodule InsurLedgerWeb.Api.P2P.TransferJSON do
  @moduledoc """
  JSON rendering for P2P transfer history.
  """

  @doc """
  Renders a list of transfers.
  """
  def index(%{transfers: transfers}) do
    %{data: Enum.map(transfers, &transfer_data/1)}
  end

  defp transfer_data(transfer) when is_map(transfer) do
    %{
      id: transfer.id,
      intent_id: transfer.intent_id,
      from_user_id: transfer.from_user_id,
      to_user_id: transfer.to_user_id,
      amount_cents: transfer.amount_cents,
      currency: transfer.currency,
      reference: transfer.reference,
      completed_at: transfer.completed_at
    }
  end
end
