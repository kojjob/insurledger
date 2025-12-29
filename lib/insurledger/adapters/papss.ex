defmodule InsurLedger.Adapters.PAPSS do
  @moduledoc """
  Adapter for Pan-African Payment and Settlement System (PAPSS).

  PAPSS enables instant cross-border payments across Africa, operating
  through the African Continental Free Trade Area (AfCFTA).

  ## Supported Corridors (Phase 1)
  - Ghana (GHS) ↔ West African CFA Franc zone (XOF)
  - Ghana (GHS) ↔ Nigeria (NGN)

  ## Reference Formats
  - PAPSS references start with "PAPSS_" followed by a unique identifier
  - Example: PAPSS_ABC123456789

  ## Integration Notes
  In production, this adapter would:
  1. Connect to PAPSS via ISO 20022 messaging
  2. Handle FX rate quotes and confirmations
  3. Process settlement notifications
  4. Implement compliance checks (AML/CFT)
  """

  require Logger

  @doc """
  Initiates a cross-border transfer through PAPSS.

  ## Parameters
  - `intent` - Map containing:
    - `:source_phone` - Sender's phone number
    - `:destination_phone` - Recipient's phone number
    - `:amount` - Amount in source currency's smallest unit
    - `:source_currency` - Source currency code
    - `:destination_currency` - Destination currency code
    - `:description` - Transaction description
  - `destination_country` - ISO country code (e.g., "CI", "NG")

  ## Returns
  - `{:ok, reference}` - PAPSS transaction reference
  - `{:error, reason}` - Error with reason
  """
  def initiate_transfer(intent, destination_country) do
    Logger.info("PAPSS: Initiating cross-border transfer to #{destination_country}")
    Logger.info("PAPSS: Amount #{intent.amount} #{Map.get(intent, :source_currency, "GHS")}")

    # In production, this would:
    # 1. Request FX rate lock
    # 2. Submit ISO 20022 payment initiation message
    # 3. Wait for acknowledgment

    reference = generate_reference()

    Logger.info("PAPSS: Transfer initiated with reference #{reference}")

    {:ok, reference}
  end

  @doc """
  Gets a real-time FX quote from PAPSS.

  ## Parameters
  - `source_currency` - Source currency code
  - `destination_currency` - Destination currency code
  - `amount` - Amount in source currency

  ## Returns
  - `{:ok, quote}` - FX quote with rate and expiry
  - `{:error, reason}` - Quote unavailable
  """
  def get_fx_quote(source_currency, destination_currency, amount) do
    Logger.info("PAPSS: Getting FX quote #{source_currency}/#{destination_currency} for #{amount}")

    # In production, would call PAPSS FX service
    rate = get_indicative_rate(source_currency, destination_currency)

    {:ok, %{
      source_currency: source_currency,
      destination_currency: destination_currency,
      source_amount: amount,
      destination_amount: round(amount * rate),
      rate: rate,
      quote_id: generate_quote_id(),
      expires_at: DateTime.add(DateTime.utc_now(), 300, :second)
    }}
  end

  @doc """
  Queries the status of a PAPSS transaction.

  ## Parameters
  - `reference` - PAPSS transaction reference

  ## Returns
  - `{:ok, status}` - Transaction status
  - `{:error, reason}` - Error
  """
  def get_status(reference) do
    Logger.info("PAPSS: Querying status for #{reference}")

    # In production, would call PAPSS status API
    {:ok, %{
      reference: reference,
      status: :completed,
      settlement_status: :settled,
      completed_at: DateTime.utc_now()
    }}
  end

  @doc """
  Validates a recipient in the destination country.

  ## Parameters
  - `phone` - Recipient phone number
  - `country` - Destination country code

  ## Returns
  - `{:ok, recipient}` - Validated recipient info
  - `{:error, reason}` - Validation failed
  """
  def validate_recipient(phone, country) do
    Logger.info("PAPSS: Validating recipient in #{country}")

    # In production, would call destination country's validation service
    {:ok, %{
      phone: phone,
      country: country,
      name: "Recipient Name",
      status: :active
    }}
  end

  @doc """
  Processes a callback from PAPSS.

  ## Parameters
  - `payload` - Callback payload from PAPSS

  ## Returns
  - `{:ok, callback_data}` - Parsed callback data
  - `{:error, reason}` - Invalid callback
  """
  def process_callback(payload) do
    {:ok, %{
      reference: payload["reference"],
      status: normalize_status(payload["status"]),
      destination_amount: payload["destination_amount"],
      destination_currency: payload["destination_currency"],
      settlement_time: parse_timestamp(payload["settlement_time"])
    }}
  end

  # Private functions

  defp generate_reference do
    random = :crypto.strong_rand_bytes(8) |> Base.encode16(case: :upper)
    "PAPSS_#{random}"
  end

  defp generate_quote_id do
    :crypto.strong_rand_bytes(8) |> Base.encode16(case: :upper)
  end

  defp get_indicative_rate("GHS", "XOF"), do: 50.0   # 1 GHS ≈ 50 XOF (CFA Franc)
  defp get_indicative_rate("GHS", "NGN"), do: 130.0  # 1 GHS ≈ 130 NGN
  defp get_indicative_rate("XOF", "GHS"), do: 0.02   # 1 XOF ≈ 0.02 GHS
  defp get_indicative_rate("NGN", "GHS"), do: 0.0077 # 1 NGN ≈ 0.0077 GHS
  defp get_indicative_rate(_, _), do: 1.0

  defp normalize_status("SETTLED"), do: :completed
  defp normalize_status("COMPLETED"), do: :completed
  defp normalize_status("FAILED"), do: :failed
  defp normalize_status("PENDING"), do: :pending
  defp normalize_status("PROCESSING"), do: :processing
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
