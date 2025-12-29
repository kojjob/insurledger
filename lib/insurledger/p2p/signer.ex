defmodule InsurLedger.P2P.Signer do
  @moduledoc """
  Handles cryptographic signing and verification of P2P QR payloads.

  Uses HMAC-SHA256 for payment request signatures to prevent tampering.
  """

  @doc """
  Signs a payload string and returns the signature.
  """
  def sign(payload) when is_binary(payload) do
    :crypto.mac(:hmac, :sha256, signing_key(), payload)
    |> Base.url_encode64(padding: false)
  end

  @doc """
  Constant-time string comparison to prevent timing attacks.
  """
  def secure_compare(a, b) when byte_size(a) != byte_size(b), do: false

  def secure_compare(a, b) do
    :crypto.hash_equals(a, b)
  end

  # ============================================================================
  # Private Functions
  # ============================================================================

  defp signing_key do
    Application.get_env(:insurledger, :p2p_signing_key) ||
      :crypto.hash(:sha256, "insurledger-p2p-dev-key-#{secret_key_base()}")
  end

  defp secret_key_base do
    Application.get_env(:insurledger, InsurLedgerWeb.Endpoint)[:secret_key_base] ||
      "development-secret-key"
  end
end
