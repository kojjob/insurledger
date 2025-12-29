defmodule InsurLedger.QR do
  @moduledoc """
  The QR context handles QR code generation and validation for payments.

  Supports two types of QR codes:
  - Static QR: Terminal-based, amount entered by customer at payment time
  - Dynamic QR: Includes specific amount, signed payload, and expiration

  Payload Format (GHQR-compatible):
  SHIKA.v1.<type>.<terminal_id>.<merchant_code>.<amount>.<reference>.<signature>.<expires>

  Security Features:
  - HMAC-SHA256 signatures for dynamic QR to prevent tampering
  - Expiration timestamps to limit QR validity
  - Real-time merchant/terminal status validation
  """

  alias InsurLedger.Merchants
  alias InsurLedger.QR.{PayloadEncoder, Signer, Validator}

  @default_expiry_minutes 15
  @max_expiry_minutes 24 * 60  # 24 hours
  @max_amount Decimal.new("10000.00")

  # ============================================================================
  # Static QR Generation
  # ============================================================================

  @doc """
  Generates a static QR payload for a terminal.

  Static QR codes are printed and displayed at merchant terminals.
  The customer scans and enters the payment amount.

  ## Parameters
  - terminal_or_id: Terminal struct or the unique terminal identifier (e.g., "TRM...")

  ## Returns
  - {:ok, %{payload: binary, type: :static, terminal_id: binary}}
  - {:error, :terminal_not_found | :terminal_inactive | :merchant_suspended}
  """
  def generate_static_qr(%InsurLedger.Merchants.Terminal{} = terminal) do
    generate_static_qr(terminal.terminal_id)
  end

  def generate_static_qr(terminal_id) when is_binary(terminal_id) do
    with {:ok, result} <- validate_terminal_for_qr(terminal_id) do
      payload = PayloadEncoder.encode_static(result.terminal, result.merchant)

      {:ok, %{
        payload: payload,
        type: :static,
        terminal_id: terminal_id,
        merchant_code: result.merchant.merchant_code
      }}
    end
  end

  # ============================================================================
  # Dynamic QR Generation
  # ============================================================================

  @doc """
  Generates a dynamic QR payload with amount and expiration.

  Dynamic QR codes are generated per-transaction and include:
  - Specific payment amount
  - Optional reference (invoice number, order ID)
  - Expiration timestamp
  - Cryptographic signature to prevent tampering

  ## Parameters
  - terminal_or_id: Terminal struct or the unique terminal identifier
  - amount_or_attrs: Integer amount (in pesewas) or Map with :amount (required), :reference (optional), :expires_in (optional, minutes)

  ## Returns
  - {:ok, %{payload: binary, type: :dynamic, amount: Decimal, ...}}
  - {:error, changeset | :terminal_not_found | :terminal_inactive | :merchant_suspended}
  """
  # Accept Terminal struct with integer amount (convenience form)
  def generate_dynamic_qr(%InsurLedger.Merchants.Terminal{} = terminal, amount) when is_integer(amount) do
    generate_dynamic_qr(terminal.terminal_id, %{amount: amount})
  end

  # Accept Terminal struct with attrs map
  def generate_dynamic_qr(%InsurLedger.Merchants.Terminal{} = terminal, attrs) when is_map(attrs) do
    generate_dynamic_qr(terminal.terminal_id, attrs)
  end

  # Main implementation with terminal_id string
  def generate_dynamic_qr(terminal_id, attrs) when is_binary(terminal_id) do
    with {:ok, validated_attrs} <- validate_dynamic_attrs(attrs),
         {:ok, result} <- validate_terminal_for_qr(terminal_id) do

      expires_at = calculate_expiry(validated_attrs[:expires_in])
      reference = validated_attrs[:reference] || ""

      payload = PayloadEncoder.encode_dynamic(
        result.terminal,
        result.merchant,
        validated_attrs.amount,
        reference,
        expires_at
      )

      {:ok, %{
        payload: payload,
        type: :dynamic,
        terminal_id: terminal_id,
        merchant_code: result.merchant.merchant_code,
        amount: validated_attrs.amount,
        reference: reference,
        expires_at: expires_at
      }}
    end
  end

  # ============================================================================
  # Payload Parsing
  # ============================================================================

  @doc """
  Parses a QR payload into its components.

  ## Parameters
  - payload: The QR payload string

  ## Returns
  - {:ok, parsed_map} with type, terminal_id, merchant_code, etc.
  - {:error, :invalid_payload}
  """
  def parse_payload(payload) do
    PayloadEncoder.decode(payload)
  end

  # ============================================================================
  # Signature Verification
  # ============================================================================

  @doc """
  Verifies the signature of a parsed QR payload.

  Static QR codes don't have signatures and always return :ok.
  Dynamic QR codes are verified against their HMAC signature.

  ## Parameters
  - parsed: Map from parse_payload/1

  ## Returns
  - :ok if signature is valid
  - {:error, :invalid_signature} if signature doesn't match
  """
  def verify_signature(%{type: :static}), do: :ok

  def verify_signature(%{type: :dynamic} = parsed) do
    Signer.verify(parsed)
  end

  # ============================================================================
  # QR Validation
  # ============================================================================

  @doc """
  Validates a QR payload for payment processing.

  Performs comprehensive validation:
  1. Parses the payload
  2. Verifies the signature (for dynamic QR)
  3. Checks expiration (for dynamic QR)
  4. Validates terminal is active
  5. Validates merchant is not suspended

  ## Parameters
  - payload: The QR payload string

  ## Returns
  - {:ok, %{valid: true, terminal: terminal, merchant: merchant, ...}}
  - {:error, reason}
  """
  def validate_qr(payload) do
    Validator.validate(payload)
  end

  # ============================================================================
  # QR Image Generation
  # ============================================================================

  @doc """
  Converts a QR payload into a scannable URL.

  Phone cameras recognize URLs and display "Open link" prompts.
  The payload is Base64-encoded and passed as a URL parameter.

  ## Parameters
  - payload: The raw QR payload string

  ## Returns
  - The payment URL with encoded payload
  """
  def payload_to_url(payload) do
    base_url = Application.get_env(:insurledger, :qr_payment_url, "http://localhost:4000/pay")
    encoded_payload = Base.url_encode64(payload, padding: false)
    "#{base_url}?p=#{encoded_payload}"
  end

  @doc """
  Decodes a URL-encoded payload back to its original form.

  ## Parameters
  - encoded: The Base64-encoded payload from URL

  ## Returns
  - {:ok, payload}
  - {:error, :invalid_encoding}
  """
  def url_to_payload(encoded) do
    case Base.url_decode64(encoded, padding: false) do
      {:ok, payload} -> {:ok, payload}
      :error -> {:error, :invalid_encoding}
    end
  end

  @doc """
  Generates a QR code image from a payload.

  The payload is automatically wrapped in a URL so that phone cameras
  can recognize it as a link and display "Open link" prompts.

  ## Parameters
  - payload: The QR payload string
  - opts: Options
    - :format - :png (default) or :svg
    - :size - Image size in pixels (default: 200)

  ## Returns
  - {:ok, image_binary}
  - {:error, reason}
  """
  def generate_qr_image(payload, opts \\ []) do
    format = Keyword.get(opts, :format, :png)
    size = Keyword.get(opts, :size, 200)

    # Wrap the payload in a URL so phone cameras can recognize it as a link
    url = payload_to_url(payload)

    case format do
      :png -> generate_png(url, size)
      :svg -> generate_svg(url, size)
      _ -> {:error, :unsupported_format}
    end
  end

  # ============================================================================
  # Private Functions
  # ============================================================================

  defp validate_terminal_for_qr(terminal_id) do
    case Merchants.get_terminal_with_merchant(terminal_id) do
      {:ok, result} -> {:ok, result}
      {:error, :not_found} -> {:error, :terminal_not_found}
      {:error, reason} -> {:error, reason}
    end
  end

  defp validate_dynamic_attrs(attrs) do
    types = %{amount: :decimal, reference: :string, expires_in: :integer}

    changeset =
      {%{}, types}
      |> Ecto.Changeset.cast(attrs, Map.keys(types))
      |> Ecto.Changeset.validate_required([:amount])
      |> validate_positive_amount()
      |> validate_max_amount()

    if changeset.valid? do
      {:ok, Ecto.Changeset.apply_changes(changeset)}
    else
      {:error, changeset}
    end
  end

  defp validate_positive_amount(changeset) do
    Ecto.Changeset.validate_change(changeset, :amount, fn :amount, amount ->
      if Decimal.compare(amount, Decimal.new("0")) == :gt do
        []
      else
        [amount: "must be greater than 0"]
      end
    end)
  end

  defp validate_max_amount(changeset) do
    Ecto.Changeset.validate_change(changeset, :amount, fn :amount, amount ->
      if Decimal.compare(amount, @max_amount) != :gt do
        []
      else
        [amount: "cannot exceed 10000.00 GHS"]
      end
    end)
  end

  defp calculate_expiry(nil), do: calculate_expiry(@default_expiry_minutes)
  defp calculate_expiry(0), do: DateTime.utc_now()

  # Allow negative values for testing expired QR codes
  defp calculate_expiry(minutes) when is_integer(minutes) and minutes < 0 do
    DateTime.add(DateTime.utc_now(), minutes * 60, :second)
  end

  defp calculate_expiry(minutes) when is_integer(minutes) do
    capped_minutes = min(minutes, @max_expiry_minutes)
    DateTime.add(DateTime.utc_now(), capped_minutes * 60, :second)
  end

  defp generate_png(payload, size) do
    scale = max(1, div(size, 21))  # Adjust scale based on QR version
    settings = %QRCode.Render.PngSettings{
      qrcode_color: {0, 0, 0},
      background_color: {255, 255, 255},
      scale: scale
    }

    case payload |> QRCode.create(:high) |> QRCode.render(:png, settings) do
      {:ok, png_binary} -> {:ok, png_binary}
      {:error, _} -> {:error, :generation_failed}
    end
  rescue
    _ -> {:error, :generation_failed}
  end

  defp generate_svg(payload, size) do
    scale = max(1, div(size, 21))
    settings = %QRCode.Render.SvgSettings{
      qrcode_color: "#000000",
      background_color: "#FFFFFF",
      scale: scale
    }

    case payload |> QRCode.create(:high) |> QRCode.render(:svg, settings) do
      {:ok, svg_binary} -> {:ok, svg_binary}
      {:error, _} -> {:error, :generation_failed}
    end
  rescue
    _ -> {:error, :generation_failed}
  end
end
