defmodule InsurLedger.QR.Signer do
  @moduledoc """
  Handles cryptographic signing and verification of QR payloads.

  Uses HMAC-SHA256 to create tamper-evident signatures for dynamic QR codes.
  This prevents attackers from modifying amounts or other payment details.
  """

  @doc """
  Signs a payload string and returns the signature.
  """
  def sign(payload) when is_binary(payload) do
    :crypto.mac(:hmac, :sha256, signing_key(), payload)
    |> Base.url_encode64(padding: false)
  end

  @doc """
  Verifies the signature of a parsed dynamic QR payload.

  Reconstructs the unsigned payload and compares the signature.
  """
  def verify(%{type: :dynamic} = parsed) do
    # Reconstruct the unsigned payload
    unsigned_payload = reconstruct_unsigned_payload(parsed)

    # Calculate expected signature
    expected_signature = sign(unsigned_payload)

    # Constant-time comparison to prevent timing attacks
    if secure_compare(expected_signature, parsed.signature) do
      :ok
    else
      {:error, :invalid_signature}
    end
  end

  def verify(_), do: :ok

  # ============================================================================
  # Private Functions
  # ============================================================================

  defp signing_key do
    # Get signing key from application config or generate a development key
    Application.get_env(:insurledger, :qr_signing_key) ||
      :crypto.hash(:sha256, "insurledger-dev-signing-key-#{secret_key_base()}")
  end

  defp secret_key_base do
    Application.get_env(:insurledger, InsurLedgerWeb.Endpoint)[:secret_key_base] ||
      "development-secret-key"
  end

  defp reconstruct_unsigned_payload(parsed) do
    # Convert to pesewas (minor units) - must match encoding format exactly
    amount_pesewas = parsed.amount |> Decimal.mult(100) |> Decimal.round(0) |> Decimal.to_integer() |> Integer.to_string()
    # Truncate to second precision to match encoding (microseconds contain dots)
    expires_str = parsed.expires_at |> DateTime.truncate(:second) |> DateTime.to_iso8601()
    ref_encoded = encode_reference(parsed.reference)

    [
      "SHIKA",
      "v1",
      "dynamic",
      parsed.terminal_id,
      parsed.merchant_code,
      amount_pesewas,
      ref_encoded,
      expires_str
    ]
    |> Enum.join(".")
  end

  defp encode_reference(""), do: "_empty_"
  defp encode_reference(ref), do: Base.url_encode64(ref, padding: false)

  # Constant-time string comparison to prevent timing attacks
  defp secure_compare(a, b) when byte_size(a) != byte_size(b), do: false

  defp secure_compare(a, b) do
    :crypto.hash_equals(a, b)
  end
end
