defmodule InsurLedger.P2P.PayloadEncoder do
  @moduledoc """
  Encodes and decodes P2P user QR payloads.

  Payload Formats:
  - Basic: SHIKA.v1.user.<user_id>.<phone_masked>
  - Request: SHIKA.v1.user_request.<user_id>.<phone_masked>.<amount>.<note>.<expires>.<signature>
  """

  alias InsurLedger.P2P.Signer

  @version "v1"
  @prefix "SHIKA"

  # ============================================================================
  # Encoding
  # ============================================================================

  @doc """
  Encodes a basic user QR payload.
  """
  def encode_user(user) do
    phone_masked = mask_phone(user.phone)
    "#{@prefix}.#{@version}.user.#{user.id}.#{phone_masked}"
  end

  @doc """
  Encodes a user payment request QR with signature.
  """
  def encode_user_request(user, amount, note, expires_at) do
    phone_masked = mask_phone(user.phone)
    expires_str = expires_at |> DateTime.truncate(:second) |> DateTime.to_iso8601()
    note_encoded = encode_note(note)

    # Create payload without signature for signing
    unsigned_parts = [
      @prefix,
      @version,
      "user_request",
      user.id,
      phone_masked,
      Integer.to_string(amount),
      note_encoded,
      expires_str
    ]

    unsigned_payload = Enum.join(unsigned_parts, ".")
    signature = Signer.sign(unsigned_payload)

    "#{unsigned_payload}.#{signature}"
  end

  # ============================================================================
  # Decoding
  # ============================================================================

  @doc """
  Decodes a P2P QR payload into its components.
  """
  def decode(payload) when is_binary(payload) do
    case String.split(payload, ".") do
      [@prefix, @version, "user", user_id, phone_masked] ->
        {:ok, %{
          type: :user,
          user_id: user_id,
          phone_masked: phone_masked,
          raw_payload: payload
        }}

      [@prefix, @version, "user_request" | rest] when length(rest) >= 5 ->
        decode_user_request(rest, payload)

      _ ->
        {:error, :invalid_qr}
    end
  end

  def decode(_), do: {:error, :invalid_qr}

  defp decode_user_request(parts, raw_payload) do
    case parts do
      [user_id, phone_masked, amount_str, note_encoded, expires_str, signature] ->
        with {:ok, amount} <- parse_amount(amount_str),
             {:ok, expires_at} <- parse_datetime(expires_str),
             :ok <- verify_signature(raw_payload, signature) do
          {:ok, %{
            type: :user_request,
            user_id: user_id,
            phone_masked: phone_masked,
            amount: amount,
            note: decode_note(note_encoded),
            expires_at: expires_at,
            signature: signature,
            raw_payload: raw_payload
          }}
        else
          {:error, :invalid_signature} -> {:error, :invalid_signature}
          _ -> {:error, :invalid_qr}
        end

      _ ->
        {:error, :invalid_qr}
    end
  end

  defp verify_signature(raw_payload, provided_signature) do
    # Extract unsigned payload (everything before the last part)
    parts = String.split(raw_payload, ".")
    unsigned_parts = Enum.take(parts, length(parts) - 1)
    unsigned_payload = Enum.join(unsigned_parts, ".")

    expected_signature = Signer.sign(unsigned_payload)

    if Signer.secure_compare(expected_signature, provided_signature) do
      :ok
    else
      {:error, :invalid_signature}
    end
  end

  defp parse_amount(amount_str) do
    case Integer.parse(amount_str) do
      {amount, ""} when amount > 0 -> {:ok, amount}
      _ -> {:error, :invalid_amount}
    end
  end

  defp parse_datetime(datetime_str) do
    case DateTime.from_iso8601(datetime_str) do
      {:ok, datetime, _} -> {:ok, datetime}
      _ -> {:error, :invalid_datetime}
    end
  end

  defp mask_phone(phone) do
    prefix = String.slice(phone, 0, 4)
    suffix = String.slice(phone, -6, 6)
    "#{prefix}***#{suffix}"
  end

  defp encode_note(""), do: "_empty_"
  defp encode_note(note), do: Base.url_encode64(note, padding: false)

  defp decode_note("_empty_"), do: ""
  defp decode_note(encoded) do
    case Base.url_decode64(encoded, padding: false) do
      {:ok, note} -> note
      _ -> encoded
    end
  end
end
