defmodule InsurLedger.QR.Validator do
  @moduledoc """
  Validates QR payloads for payment processing.

  Performs comprehensive validation including:
  - Payload format and parsing
  - Signature verification (for dynamic QR)
  - Expiration checking (for dynamic QR)
  - Terminal status validation
  - Merchant status validation
  """

  alias InsurLedger.QR.{PayloadEncoder, Signer}
  alias InsurLedger.Cache

  @doc """
  Validates a QR payload for payment processing.

  ## Returns
  - {:ok, validation_result} with terminal, merchant, and payment info
  - {:error, reason}
  """
  def validate(payload) when is_binary(payload) do
    with {:ok, parsed} <- parse_payload(payload),
         :ok <- verify_signature(parsed),
         :ok <- check_expiration(parsed),
         {:ok, hierarchy} <- validate_merchant_hierarchy(parsed) do

      {:ok, build_validation_result(parsed, hierarchy)}
    end
  end

  def validate(_), do: {:error, :invalid_payload}

  # ============================================================================
  # Private Functions
  # ============================================================================

  defp parse_payload(payload) do
    case PayloadEncoder.decode(payload) do
      {:ok, parsed} -> {:ok, parsed}
      {:error, _} -> {:error, :invalid_payload}
    end
  end

  defp verify_signature(%{type: :static}), do: :ok

  defp verify_signature(%{type: :dynamic} = parsed) do
    Signer.verify(parsed)
  end

  defp check_expiration(%{type: :static}), do: :ok

  defp check_expiration(%{type: :dynamic, expires_at: expires_at}) do
    if DateTime.compare(expires_at, DateTime.utc_now()) == :gt do
      :ok
    else
      {:error, :qr_expired}
    end
  end

  defp validate_merchant_hierarchy(%{terminal_id: terminal_id}) do
    # Hot path optimization: Cache lookup first (~1-5μs), DB fallback (~1-5ms)
    case Cache.get_terminal_with_merchant(terminal_id) do
      {:ok, result} -> {:ok, result}
      {:error, :not_found} -> {:error, :terminal_not_found}
      {:error, :terminal_inactive} -> {:error, :terminal_inactive}
      {:error, :merchant_suspended} -> {:error, :merchant_suspended}
    end
  end

  defp build_validation_result(%{type: :static} = parsed, hierarchy) do
    %{
      valid: true,
      type: :static,
      terminal: hierarchy.terminal,
      location: hierarchy.location,
      merchant: hierarchy.merchant,
      terminal_id: parsed.terminal_id,
      merchant_code: parsed.merchant_code,
      currency: parsed.currency,
      country_code: parsed.country_code
    }
  end

  defp build_validation_result(%{type: :dynamic} = parsed, hierarchy) do
    %{
      valid: true,
      type: :dynamic,
      terminal: hierarchy.terminal,
      location: hierarchy.location,
      merchant: hierarchy.merchant,
      terminal_id: parsed.terminal_id,
      merchant_code: parsed.merchant_code,
      amount: parsed.amount,
      reference: parsed.reference,
      expires_at: parsed.expires_at,
      currency: parsed.currency,
      country_code: parsed.country_code
    }
  end
end
