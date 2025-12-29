defmodule InsurLedger.QR.PayloadEncoder do
  @moduledoc """
  Encodes and decodes QR payloads in GHQR-compatible format.

  Payload Format:
  SHIKA.v1.<type>.<terminal_id>.<merchant_code>.<data>

  Static: SHIKA.v1.static.<terminal_id>.<merchant_code>
  Dynamic: SHIKA.v1.dynamic.<terminal_id>.<merchant_code>.<amount>.<ref>.<sig>.<expires>
  """

  alias InsurLedger.QR.Signer

  @version "v1"
  @prefix "SHIKA"
  @currency "GHS"
  @country_code "GH"

  # ============================================================================
  # Encoding
  # ============================================================================

  @doc """
  Encodes a static QR payload.
  """
  def encode_static(terminal, merchant) do
    "#{@prefix}.#{@version}.static.#{terminal.terminal_id}.#{merchant.merchant_code}"
  end

  @doc """
  Encodes a dynamic QR payload with signature.

  Amount is encoded as minor units (pesewas) to avoid decimal point delimiter conflicts.
  """
  def encode_dynamic(terminal, merchant, amount, reference, expires_at) do
    # Convert to pesewas (minor units) - multiply by 100 and convert to integer string
    amount_pesewas = amount |> Decimal.mult(100) |> Decimal.round(0) |> Decimal.to_integer() |> Integer.to_string()
    # Truncate to second precision to avoid microseconds (which contain dots)
    expires_str = expires_at |> DateTime.truncate(:second) |> DateTime.to_iso8601()
    ref_encoded = encode_reference(reference)

    # Create payload without signature for signing
    unsigned_parts = [
      @prefix,
      @version,
      "dynamic",
      terminal.terminal_id,
      merchant.merchant_code,
      amount_pesewas,
      ref_encoded,
      expires_str
    ]

    unsigned_payload = Enum.join(unsigned_parts, ".")

    # Generate signature
    signature = Signer.sign(unsigned_payload)

    # Return full payload with signature
    "#{unsigned_payload}.#{signature}"
  end

  # ============================================================================
  # Decoding
  # ============================================================================

  @doc """
  Decodes a QR payload into its components.
  """
  def decode(payload) when is_binary(payload) do
    case String.split(payload, ".") do
      [@prefix, @version, "static", terminal_id, merchant_code] ->
        {:ok, %{
          type: :static,
          terminal_id: terminal_id,
          merchant_code: merchant_code,
          currency: @currency,
          country_code: @country_code,
          raw_payload: payload
        }}

      [@prefix, @version, "dynamic" | rest] when length(rest) >= 5 ->
        decode_dynamic(rest, payload)

      _ ->
        {:error, :invalid_payload}
    end
  end

  def decode(_), do: {:error, :invalid_payload}

  # ============================================================================
  # Private Functions
  # ============================================================================

  defp decode_dynamic(parts, raw_payload) do
    # Parts: [terminal_id, merchant_code, amount_pesewas, ref, expires, signature]
    # Amount is in pesewas (minor units) to avoid decimal delimiter conflicts

    case parts do
      [terminal_id, merchant_code, amount_pesewas_str, ref_encoded, expires_str, signature] ->
        with {:ok, amount} <- parse_amount_pesewas(amount_pesewas_str),
             {:ok, expires_at} <- parse_datetime(expires_str) do
          {:ok, %{
            type: :dynamic,
            terminal_id: terminal_id,
            merchant_code: merchant_code,
            amount: amount,
            reference: decode_reference(ref_encoded),
            expires_at: expires_at,
            signature: signature,
            currency: @currency,
            country_code: @country_code,
            raw_payload: raw_payload
          }}
        else
          _ -> {:error, :invalid_payload}
        end

      _ ->
        {:error, :invalid_payload}
    end
  end

  defp parse_amount_pesewas(pesewas_str) do
    case Integer.parse(pesewas_str) do
      {pesewas, ""} ->
        # Convert pesewas back to GHS (divide by 100) with 2 decimal places
        amount = Decimal.div(Decimal.new(pesewas), 100) |> Decimal.round(2)
        {:ok, amount}
      _ ->
        {:error, :invalid_amount}
    end
  end

  defp parse_datetime(datetime_str) do
    case DateTime.from_iso8601(datetime_str) do
      {:ok, datetime, _} -> {:ok, datetime}
      _ -> {:error, :invalid_datetime}
    end
  end

  # Reference encoding: empty string -> "_empty_", otherwise Base64 URL encode
  defp encode_reference(""), do: "_empty_"
  defp encode_reference(ref), do: Base.url_encode64(ref, padding: false)

  defp decode_reference("_empty_"), do: ""
  defp decode_reference(encoded) do
    case Base.url_decode64(encoded, padding: false) do
      {:ok, ref} -> ref
      _ -> encoded  # Fallback to raw value
    end
  end
end
