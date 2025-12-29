defmodule InsurLedgerWeb.Api.P2P.IntentJSON do
  @moduledoc """
  JSON rendering for P2P transfer intents.
  """

  alias InsurLedger.P2P.{P2PTransferIntent, P2PTransfer}

  @doc """
  Renders a list of intents.
  """
  def index(%{intents: intents}) do
    %{data: Enum.map(intents, &intent_data/1)}
  end

  @doc """
  Renders a single intent.
  """
  def show(%{intent: intent}) do
    %{data: intent_data(intent)}
  end

  @doc """
  Renders a confirmed intent with transfer details.
  """
  def confirmed(%{intent: intent, transfer: transfer}) do
    %{
      data: %{
        intent: intent_data(intent),
        transfer: transfer_data(transfer)
      }
    }
  end

  defp intent_data(%P2PTransferIntent{} = intent) do
    %{
      id: intent.id,
      from_user_id: intent.from_user_id,
      to_user_id: intent.to_user_id,
      amount_cents: intent.amount_cents,
      currency: intent.currency,
      reference: intent.reference,
      status: intent.status,
      failure_reason: intent.failure_reason,
      inserted_at: intent.inserted_at,
      updated_at: intent.updated_at
    }
  end

  defp transfer_data(%P2PTransfer{} = transfer) do
    %{
      id: transfer.id,
      intent_id: transfer.intent_id,
      ledger_tx_id: transfer.ledger_tx_id,
      status: transfer.status,
      completed_at: transfer.inserted_at
    }
  end
end
