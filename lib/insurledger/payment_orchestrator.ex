defmodule InsurLedger.PaymentOrchestrator do
  @moduledoc """
  Orchestrates payments across different payment rails based on transaction type.

  The PaymentOrchestrator is the smart routing layer that:
  - Routes domestic payments through GhIPSS MMI (Ghana Interbank Payment System)
  - Routes cross-border payments through PAPSS (Pan-African Payment and Settlement System)
  - Records shadow ledger entries for analytics (without holding actual funds)

  ## Payment Types
  - `:domestic` - Ghana-to-Ghana payments via GhIPSS Mobile Money Interoperability
  - `:cross_border` - International payments via PAPSS

  ## Shadow Ledger
  InsurLedger maintains a shadow ledger for analytics and reconciliation purposes.
  The actual funds flow through external rails (GhIPSS/PAPSS), but we record
  mirror entries to track transaction volumes, fees, and user balances.

  ## Example

      intent = %{
        type: :domestic,
        amount: 50_00,  # 50 GHS in pesewas
        source_phone: "+233241234567",
        destination_phone: "+233209876543",
        description: "Payment for goods"
      }

      {:ok, result} = PaymentOrchestrator.execute_payment(intent)
  """

  alias InsurLedger.Adapters.{GhIPSS, PAPSS}
  alias InsurLedger.Ledger
  alias InsurLedger.PaymentOrchestrator.{Payment, FeeCalculator, Validator}
  alias InsurLedger.Repo

  # Transaction limits in pesewas
  @max_single_transaction 1_000_000_00  # 1,000,000 GHS

  # Supported PAPSS countries with their currencies
  @papss_countries [
    %{code: "GH", name: "Ghana", currency: "GHS"},
    %{code: "CI", name: "Côte d'Ivoire", currency: "XOF"},
    %{code: "NG", name: "Nigeria", currency: "NGN"},
    %{code: "SN", name: "Senegal", currency: "XOF"},
    %{code: "BJ", name: "Benin", currency: "XOF"},
    %{code: "TG", name: "Togo", currency: "XOF"},
    %{code: "BF", name: "Burkina Faso", currency: "XOF"},
    %{code: "ML", name: "Mali", currency: "XOF"},
    %{code: "NE", name: "Niger", currency: "XOF"},
    %{code: "GW", name: "Guinea-Bissau", currency: "XOF"}
  ]

  @doc """
  Executes a payment based on the intent type.

  ## Parameters
  - `intent` - A map containing payment details:
    - `:type` - Either `:domestic` or `:cross_border`
    - `:amount` - Amount in pesewas (smallest currency unit)
    - `:source_phone` - Sender's phone number
    - `:destination_phone` - Recipient's phone number
    - `:source_shadow_account_id` - Shadow ledger account for sender
    - `:destination_shadow_account_id` - Shadow ledger account for recipient
    - `:description` - Payment description
    - `:idempotency_key` - Unique key for idempotent processing

  ## Returns
  - `{:ok, result}` - Payment successful with reference and ledger entry
  - `{:error, reason}` - Payment failed with error reason
  """
  def execute_payment(intent) do
    with :ok <- validate_intent(intent),
         :ok <- check_limits(intent),
         {:ok, existing} <- check_idempotency(intent) do
      case existing do
        nil -> process_payment(intent)
        payment -> {:ok, format_result(payment)}
      end
    end
  end

  @doc """
  Retrieves the status of a payment by its reference.
  """
  def get_payment_status(reference) do
    case Repo.get_by(Payment, reference: reference) do
      nil -> {:error, :not_found}
      payment -> {:ok, payment}
    end
  end

  @doc """
  Returns list of countries supported by PAPSS for cross-border payments.
  """
  def supported_countries do
    @papss_countries
  end

  @doc """
  Gets a foreign exchange quote for a currency pair.

  ## Parameters
  - `source_currency` - Source currency code (e.g., "GHS")
  - `destination_currency` - Destination currency code (e.g., "XOF")
  - `amount` - Amount in source currency's smallest unit

  ## Returns
  - `{:ok, quote}` - Quote with rate and converted amount
  - `{:error, :unsupported_currency_pair}` - Currency pair not supported
  """
  def get_fx_quote(source_currency, destination_currency, amount) do
    if supported_currency_pair?(source_currency, destination_currency) do
      # In production, this would call PAPSS for real-time rates
      # For now, use indicative rates
      rate = get_indicative_rate(source_currency, destination_currency)
      destination_amount = round(amount * rate)

      {:ok, %{
        source_currency: source_currency,
        destination_currency: destination_currency,
        source_amount: amount,
        destination_amount: destination_amount,
        rate: rate,
        expires_at: DateTime.add(DateTime.utc_now(), 300, :second)  # 5 min expiry
      }}
    else
      {:error, :unsupported_currency_pair}
    end
  end

  @doc """
  Validates a recipient for a payment.

  ## Parameters
  - `type` - Either `:domestic` or `:cross_border`
  - `recipient` - Phone number (domestic) or map with phone and country (cross-border)
  """
  def validate_recipient(:domestic, phone) when is_binary(phone) do
    case Validator.validate_ghana_phone(phone) do
      :ok ->
        # In production, would call GhIPSS to validate and get name
        {:ok, %{
          phone: phone,
          network: detect_network(phone),
          name: "Mobile Money User"  # Would come from GhIPSS lookup
        }}
      {:error, _} ->
        {:error, :invalid_recipient}
    end
  end

  def validate_recipient(:cross_border, %{phone: phone, country: country}) do
    if country_supported?(country) do
      {:ok, %{
        phone: phone,
        country: country,
        name: "Recipient"  # Would come from PAPSS lookup
      }}
    else
      {:error, :unsupported_country}
    end
  end

  def validate_recipient(_, _), do: {:error, :invalid_recipient}

  @doc """
  Calculates fees for a payment intent.

  Fee structure:
  - Platform fee: 0.5% - 1% depending on amount tier
  - Network fee: Fixed fee based on payment type
  - FX margin: 1.5% for cross-border (built into rate)
  - PAPSS fee: Fixed fee for cross-border

  ## Returns
  - `{:ok, fees}` - Fee breakdown with total
  """
  def calculate_fees(intent) do
    FeeCalculator.calculate(intent)
  end

  @doc """
  Handles webhook callbacks from payment rails.

  ## Parameters
  - `source` - Either `:ghipss` or `:papss`
  - `callback_data` - The callback payload from the payment rail
  """
  def handle_callback(source, callback_data) do
    case Repo.get_by(Payment, reference: callback_data.reference) do
      nil ->
        {:error, :payment_not_found}

      payment ->
        update_payment_from_callback(payment, source, callback_data)
    end
  end

  # Private Functions

  defp validate_intent(%{amount: amount}) when amount <= 0 do
    {:error, :invalid_amount}
  end

  defp validate_intent(%{type: :domestic} = intent) do
    with :ok <- Validator.validate_ghana_phone(intent.source_phone),
         :ok <- Validator.validate_ghana_phone(intent.destination_phone) do
      :ok
    else
      {:error, _} -> {:error, :invalid_phone_format}
    end
  end

  defp validate_intent(%{type: :cross_border} = intent) do
    with :ok <- Validator.validate_ghana_phone(intent.source_phone),
         :ok <- validate_country(intent.destination_country),
         :ok <- validate_currency_country_match(intent) do
      :ok
    else
      error -> error
    end
  end

  defp validate_intent(_), do: {:error, :invalid_intent}

  defp validate_country(country_code) do
    if country_supported?(country_code) do
      :ok
    else
      {:error, :unsupported_country}
    end
  end

  defp validate_currency_country_match(%{destination_country: country, destination_currency: currency}) do
    expected = get_country_currency(country)
    if expected == currency do
      :ok
    else
      {:error, :currency_country_mismatch}
    end
  end

  defp validate_currency_country_match(_), do: :ok

  defp check_limits(%{amount: amount}) when amount > @max_single_transaction do
    {:error, :exceeds_transaction_limit}
  end

  defp check_limits(_), do: :ok

  defp check_idempotency(%{idempotency_key: key}) when is_binary(key) do
    case Repo.get_by(Payment, idempotency_key: key) do
      nil -> {:ok, nil}
      payment -> {:ok, payment}
    end
  end

  defp check_idempotency(_), do: {:ok, nil}

  defp process_payment(%{type: :domestic} = intent) do
    # Check for simulated errors (for testing)
    if Map.get(intent, :_simulate_ghipss_error) do
      {:error, :payment_rail_unavailable}
    else
      Repo.transaction(fn ->
        with {:ok, payment} <- create_payment_record(intent, :ghipss),
             {:ok, ghipss_ref} <- GhIPSS.initiate_transfer(intent),
             {:ok, updated_payment} <- update_payment_reference(payment, ghipss_ref),
             {:ok, ledger_entry} <- record_shadow_entries(intent, ghipss_ref) do
          format_result(updated_payment, ledger_entry)
        else
          {:error, reason} ->
            Repo.rollback(reason)
        end
      end)
    end
  end

  defp process_payment(%{type: :cross_border} = intent) do
    # Check for simulated errors (for testing)
    if Map.get(intent, :_simulate_papss_error) do
      {:error, :payment_rail_unavailable}
    else
      Repo.transaction(fn ->
        with {:ok, fx_quote} <- get_fx_quote(
               intent.source_currency,
               intent.destination_currency,
               intent.amount
             ),
             {:ok, payment} <- create_payment_record(intent, :papss),
             {:ok, papss_ref} <- PAPSS.initiate_transfer(intent, intent.destination_country),
             {:ok, updated_payment} <- update_payment_reference(payment, papss_ref),
             {:ok, ledger_entry} <- record_shadow_entries(intent, papss_ref) do
          format_result(updated_payment, ledger_entry, fx_quote)
        else
          {:error, reason} ->
            Repo.rollback(reason)
        end
      end)
    end
  end

  defp create_payment_record(intent, rail) do
    %Payment{}
    |> Payment.changeset(%{
      type: intent.type,
      rail: rail,
      amount: intent.amount,
      currency: Map.get(intent, :currency, "GHS"),
      source_phone: intent.source_phone,
      destination_phone: intent.destination_phone,
      description: intent.description,
      idempotency_key: intent.idempotency_key,
      status: :pending
    })
    |> Repo.insert()
  end

  defp update_payment_reference(payment, reference) do
    payment
    |> Payment.reference_changeset(%{reference: reference})
    |> Repo.update()
  end

  defp record_shadow_entries(intent, external_ref) do
    tx_id = Ecto.UUID.generate()
    description = "#{intent.description} [Ref: #{external_ref}]"

    source_account = Ledger.get_account!(intent.source_shadow_account_id)
    dest_account = Ledger.get_account!(intent.destination_shadow_account_id)

    # Record shadow entry - debit source, credit destination
    with {:ok, _debit} <- Ledger.debit(source_account, intent.amount, tx_id, description),
         {:ok, credit} <- Ledger.credit(dest_account, intent.amount, tx_id, description) do
      {:ok, credit}
    end
  end

  defp format_result(payment, ledger_entry \\ nil, fx_quote \\ nil) do
    result = %{
      reference: payment.reference,
      status: payment.status,
      ledger_entry: ledger_entry
    }

    if fx_quote do
      Map.merge(result, %{
        fx_rate: fx_quote.rate,
        destination_amount: fx_quote.destination_amount
      })
    else
      result
    end
  end

  defp update_payment_from_callback(payment, _source, callback_data) do
    status = case callback_data.status do
      "SUCCESS" -> :completed
      "SETTLED" -> :completed
      "FAILED" -> :failed
      _ -> :pending
    end

    changes = %{status: status}
    changes = if callback_data[:error_code], do: Map.put(changes, :error_code, callback_data.error_code), else: changes
    changes = if callback_data[:external_reference], do: Map.put(changes, :external_reference, callback_data.external_reference), else: changes

    payment
    |> Payment.status_changeset(changes)
    |> Repo.update()
  end

  defp country_supported?(code) do
    Enum.any?(@papss_countries, &(&1.code == code))
  end

  defp get_country_currency(code) do
    country = Enum.find(@papss_countries, &(&1.code == code))
    if country, do: country.currency, else: nil
  end

  defp supported_currency_pair?("GHS", dest) do
    dest in ["XOF", "NGN"]
  end

  defp supported_currency_pair?(_, _), do: false

  defp get_indicative_rate("GHS", "XOF"), do: 50.0   # 1 GHS ≈ 50 XOF
  defp get_indicative_rate("GHS", "NGN"), do: 130.0  # 1 GHS ≈ 130 NGN
  defp get_indicative_rate(_, _), do: 1.0

  defp detect_network(phone) do
    # Ghana mobile network prefixes
    prefix = String.slice(phone, 4, 2)
    case prefix do
      p when p in ["24", "54", "55", "59"] -> "MTN"
      p when p in ["20", "50"] -> "Vodafone"
      p when p in ["26", "56"] -> "AirtelTigo"
      p when p in ["27", "57"] -> "AirtelTigo"
      _ -> "Unknown"
    end
  end
end
