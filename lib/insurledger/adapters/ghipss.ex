defmodule InsurLedger.Adapters.GhIPSS do
  @moduledoc """
  Adapter for Ghana Interbank Payment and Settlement Systems (GhIPSS) MMI.

  GhIPSS Mobile Money Interoperability (MMI) enables instant transfers between
  different mobile money networks in Ghana:
  - MTN Mobile Money
  - Vodafone Cash
  - AirtelTigo Money

  ## Reference Formats
  - GhIPSS references start with "GH" followed by a unique identifier
  - Example: GH1234567890AB

  ## Integration Notes
  In production, this adapter would:
  1. Authenticate with GhIPSS API using mTLS
  2. Submit transfer requests via REST/SOAP API
  3. Handle async callbacks for status updates
  4. Implement retry logic with exponential backoff
  """

  require Logger

  @doc """
  Initiates a mobile money transfer through GhIPSS MMI.

  ## Parameters
  - `intent` - Map containing:
    - `:source_phone` - Sender's mobile money number
    - `:destination_phone` - Recipient's mobile money number
    - `:amount` - Amount in pesewas
    - `:description` - Transaction description

  ## Returns
  - `{:ok, reference}` - GhIPSS transaction reference
  - `{:error, reason}` - Error with reason
  """
  def initiate_transfer(intent) do
    Logger.info("GhIPSS: Initiating transfer from #{mask_phone(intent.source_phone)} to #{mask_phone(intent.destination_phone)} for #{intent.amount} pesewas")

    # In production, this would call the GhIPSS API
    # For now, generate a mock reference
    reference = generate_reference()

    Logger.info("GhIPSS: Transfer initiated with reference #{reference}")

    {:ok, reference}
  end

  @doc """
  Queries the status of a GhIPSS transaction.

  ## Parameters
  - `reference` - GhIPSS transaction reference

  ## Returns
  - `{:ok, status}` - Transaction status map
  - `{:error, reason}` - Error with reason
  """
  def get_status(reference) do
    Logger.info("GhIPSS: Querying status for #{reference}")

    # In production, would call GhIPSS status API
    {:ok, %{
      reference: reference,
      status: :completed,
      completed_at: DateTime.utc_now()
    }}
  end

  @doc """
  Validates a mobile money account.

  ## Parameters
  - `phone` - Phone number to validate

  ## Returns
  - `{:ok, account_info}` - Account validation result
  - `{:error, reason}` - Validation failed
  """
  def validate_account(phone) do
    Logger.info("GhIPSS: Validating account #{mask_phone(phone)}")

    # In production, would call GhIPSS account validation
    {:ok, %{
      phone: phone,
      network: detect_network(phone),
      name: "Mobile Money User",
      status: :active
    }}
  end

  @doc """
  Processes a callback from GhIPSS.

  ## Parameters
  - `payload` - Callback payload from GhIPSS

  ## Returns
  - `{:ok, callback_data}` - Parsed callback data
  - `{:error, reason}` - Invalid callback
  """
  def process_callback(payload) do
    # Validate callback signature in production
    {:ok, %{
      reference: payload["reference"],
      status: normalize_status(payload["status"]),
      external_reference: payload["mmi_reference"],
      completed_at: parse_timestamp(payload["timestamp"])
    }}
  end

  # Private functions

  defp generate_reference do
    random = :crypto.strong_rand_bytes(6) |> Base.encode16(case: :upper)
    "GH#{random}"
  end

  defp mask_phone(phone) do
    # Mask phone for logging: +233XXXXXXXX123 -> +233***XXX123
    if String.length(phone) > 8 do
      prefix = String.slice(phone, 0, 4)
      suffix = String.slice(phone, -3, 3)
      "#{prefix}******#{suffix}"
    else
      "***"
    end
  end

  defp detect_network(phone) do
    prefix = String.slice(phone, 4, 2)
    case prefix do
      p when p in ["24", "54", "55", "59"] -> "MTN"
      p when p in ["20", "50"] -> "Vodafone"
      p when p in ["26", "27", "56", "57"] -> "AirtelTigo"
      _ -> "Unknown"
    end
  end

  defp normalize_status("SUCCESS"), do: :completed
  defp normalize_status("COMPLETED"), do: :completed
  defp normalize_status("FAILED"), do: :failed
  defp normalize_status("PENDING"), do: :pending
  defp normalize_status(_), do: :unknown

  defp parse_timestamp(nil), do: DateTime.utc_now()
  defp parse_timestamp(timestamp) when is_binary(timestamp) do
    case DateTime.from_iso8601(timestamp) do
      {:ok, dt, _} -> dt
      _ -> DateTime.utc_now()
    end
  end
  defp parse_timestamp(_), do: DateTime.utc_now()
end
