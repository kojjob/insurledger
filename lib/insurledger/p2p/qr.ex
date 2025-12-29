defmodule InsurLedger.P2P.QR do
  @moduledoc """
  QR code encoding for P2P payments.

  Supports two types:
  - **Static QR**: Contains only the public_id, used for general "pay me" scenarios
  - **Dynamic QR**: Contains amount and is HMAC-signed to prevent tampering

  ## Security

  Dynamic QRs include an HMAC-SHA256 signature to ensure:
  - Amount cannot be modified by the scanner
  - QR version must match (invalidates old QRs if user regenerates)

  The signature uses a server-side secret + the profile's qr_version,
  so regenerating a user's QR invalidates all previous dynamic QRs.
  """

  alias InsurLedger.P2P.P2PProfile

  @type_static "static"
  @type_dynamic "dynamic"

  @doc """
  Encodes a static QR payload for the given profile.

  Static QRs don't include an amount - the sender specifies it.

  ## Example

      iex> encode_static(profile)
      "eyJ0IjoicDJwIiwidCI6InN0YXRpYyIsInAiOiI1NTBlODQwMC4uLiJ9"
  """
  @spec encode_static(P2PProfile.t()) :: String.t()
  def encode_static(%P2PProfile{public_id: public_id}) do
    %{
      "t" => "p2p",
      "v" => @type_static,
      "p" => public_id
    }
    |> Jason.encode!()
    |> Base.url_encode64(padding: false)
  end

  @doc """
  Encodes a dynamic QR payload with a specific amount.

  Dynamic QRs include an HMAC signature to prevent tampering.
  The signature covers: public_id, qr_version, amount_cents.

  ## Example

      iex> encode_dynamic(profile, 5000)
      "eyJ0IjoicDJwIiwidCI6ImR5bmFtaWMiLC..."
  """
  @spec encode_dynamic(P2PProfile.t(), pos_integer()) :: String.t()
  def encode_dynamic(%P2PProfile{public_id: public_id, qr_version: qr_version}, amount_cents)
      when is_integer(amount_cents) and amount_cents > 0 do
    signature = sign(public_id, qr_version, amount_cents)

    %{
      "t" => "p2p",
      "v" => @type_dynamic,
      "p" => public_id,
      "a" => amount_cents,
      "s" => signature
    }
    |> Jason.encode!()
    |> Base.url_encode64(padding: false)
  end

  @doc """
  Encodes a payment request QR with amount, optional note, and expiry.

  This is an extended dynamic QR that includes:
  - Amount (required)
  - Expiry timestamp (required)
  - Optional note/reference

  The signature covers all fields to prevent tampering.

  ## Options

  - `:note` - Optional text note (max 100 chars)
  - `:expires_at` - Unix timestamp when QR expires

  ## Example

      iex> encode_payment_request(profile, 5000, expires_at: 1700000000, note: "For lunch")
      "eyJ0IjoicDJwIiwidCI6ImR5bmFtaWMiLC..."
  """
  @spec encode_payment_request(P2PProfile.t(), pos_integer(), keyword()) :: String.t()
  def encode_payment_request(%P2PProfile{public_id: public_id, qr_version: qr_version}, amount_cents, opts)
      when is_integer(amount_cents) and amount_cents > 0 do
    expires_at = Keyword.fetch!(opts, :expires_at)
    note = Keyword.get(opts, :note)

    # Build payload
    payload = %{
      "t" => "p2p",
      "v" => @type_dynamic,
      "p" => public_id,
      "qv" => qr_version,
      "a" => amount_cents,
      "e" => expires_at
    }

    # Add optional note
    payload = if note, do: Map.put(payload, "n", note), else: payload

    # Sign with extended data
    signature = sign_extended(public_id, qr_version, amount_cents, expires_at, note)
    payload = Map.put(payload, "s", signature)

    payload
    |> Jason.encode!()
    |> Base.url_encode64(padding: false)
  end

  @doc """
  Decodes a QR payload string.

  Returns `{:ok, payload_map}` or `{:error, reason}`.

  For dynamic QRs, the signature is verified before returning.
  """
  @spec decode(String.t()) :: {:ok, map()} | {:error, atom()}
  def decode(encoded) do
    with {:ok, json} <- Base.url_decode64(encoded, padding: false),
         {:ok, payload} <- Jason.decode(json),
         :ok <- validate_payload(payload) do
      {:ok, payload}
    else
      :error -> {:error, :invalid_encoding}
      {:error, %Jason.DecodeError{}} -> {:error, :invalid_json}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Decodes and verifies a dynamic QR payload.

  Checks that:
  - The QR version matches the current profile
  - The signature is valid
  """
  @spec decode_and_verify(String.t(), P2PProfile.t()) ::
          {:ok, map()} | {:error, atom()}
  def decode_and_verify(encoded, %P2PProfile{public_id: public_id, qr_version: qr_version}) do
    with {:ok, payload} <- decode(encoded),
         :ok <- verify_dynamic(payload, public_id, qr_version) do
      {:ok, payload}
    end
  end

  # Private functions

  defp validate_payload(%{"t" => "p2p", "v" => @type_static, "p" => p})
       when is_binary(p) do
    :ok
  end

  defp validate_payload(%{"t" => "p2p", "v" => @type_dynamic, "p" => p, "a" => a, "s" => s})
       when is_binary(p) and is_integer(a) and a > 0 and is_binary(s) do
    :ok
  end

  # Extended dynamic QR with expiry (payment request)
  defp validate_payload(%{"t" => "p2p", "v" => @type_dynamic, "p" => p, "a" => a, "e" => e, "s" => s})
       when is_binary(p) and is_integer(a) and a > 0 and is_integer(e) and is_binary(s) do
    :ok
  end

  defp validate_payload(_), do: {:error, :invalid_payload}

  defp verify_dynamic(%{"v" => @type_static}, _public_id, _qr_version), do: :ok

  # Extended dynamic QR with expiry (payment request)
  defp verify_dynamic(
         %{"v" => @type_dynamic, "p" => payload_public_id, "a" => amount, "e" => expires_at, "s" => signature} = payload,
         public_id,
         qr_version
       ) do
    note = Map.get(payload, "n")

    cond do
      payload_public_id != public_id ->
        {:error, :public_id_mismatch}

      sign_extended(public_id, qr_version, amount, expires_at, note) != signature ->
        {:error, :invalid_signature}

      true ->
        :ok
    end
  end

  # Standard dynamic QR (no expiry)
  defp verify_dynamic(
         %{"v" => @type_dynamic, "p" => payload_public_id, "a" => amount, "s" => signature},
         public_id,
         qr_version
       ) do
    cond do
      payload_public_id != public_id ->
        {:error, :public_id_mismatch}

      sign(public_id, qr_version, amount) != signature ->
        {:error, :invalid_signature}

      true ->
        :ok
    end
  end

  defp sign(public_id, qr_version, amount_cents) do
    secret = signing_secret()
    data = "#{public_id}:#{qr_version}:#{amount_cents}"

    :crypto.mac(:hmac, :sha256, secret, data)
    |> Base.url_encode64(padding: false)
    |> binary_part(0, 16)
  end

  defp sign_extended(public_id, qr_version, amount_cents, expires_at, note) do
    secret = signing_secret()
    # Include all fields in signature (note is optional, use empty string if nil)
    note_part = note || ""
    data = "#{public_id}:#{qr_version}:#{amount_cents}:#{expires_at}:#{note_part}"

    :crypto.mac(:hmac, :sha256, secret, data)
    |> Base.url_encode64(padding: false)
    |> binary_part(0, 16)
  end

  defp signing_secret do
    Application.get_env(:insurledger, :p2p_qr_signing_secret) ||
      raise "Missing :p2p_qr_signing_secret in :insurledger application config"
  end
end
