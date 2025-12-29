defmodule InsurLedger.PaymentOrchestrator.Validator do
  @moduledoc """
  Validation utilities for payment orchestration.
  """

  @ghana_phone_regex ~r/^\+233[0-9]{9}$/

  @doc """
  Validates a Ghana phone number format.

  Expected format: +233XXXXXXXXX (12 characters total)
  - Must start with +233
  - Followed by 9 digits

  ## Examples

      iex> Validator.validate_ghana_phone("+233241234567")
      :ok

      iex> Validator.validate_ghana_phone("0241234567")
      {:error, :invalid_format}
  """
  def validate_ghana_phone(phone) when is_binary(phone) do
    if Regex.match?(@ghana_phone_regex, phone) do
      :ok
    else
      {:error, :invalid_format}
    end
  end

  def validate_ghana_phone(_), do: {:error, :invalid_format}

  @doc """
  Validates a phone number for a given country.
  """
  def validate_phone(phone, "GH"), do: validate_ghana_phone(phone)

  def validate_phone(phone, "CI") do
    # Côte d'Ivoire: +225 XX XX XX XX XX (10 digits after country code)
    if Regex.match?(~r/^\+225[0-9]{10}$/, phone), do: :ok, else: {:error, :invalid_format}
  end

  def validate_phone(phone, "NG") do
    # Nigeria: +234 XXX XXX XXXX (10 digits after country code)
    if Regex.match?(~r/^\+234[0-9]{10}$/, phone), do: :ok, else: {:error, :invalid_format}
  end

  def validate_phone(phone, "SN") do
    # Senegal: +221 XX XXX XX XX (9 digits after country code)
    if Regex.match?(~r/^\+221[0-9]{9}$/, phone), do: :ok, else: {:error, :invalid_format}
  end

  # Default for other WAEMU countries using +XXX format
  def validate_phone(phone, _country) do
    if Regex.match?(~r/^\+[0-9]{11,15}$/, phone), do: :ok, else: {:error, :invalid_format}
  end

  @doc """
  Validates an amount is positive and within limits.
  """
  def validate_amount(amount, min \\ 1, max \\ 1_000_000_00) do
    cond do
      not is_integer(amount) -> {:error, :invalid_type}
      amount < min -> {:error, :below_minimum}
      amount > max -> {:error, :above_maximum}
      true -> :ok
    end
  end

  @doc """
  Validates an idempotency key format.
  """
  def validate_idempotency_key(key) when is_binary(key) do
    if String.length(key) >= 16 and String.length(key) <= 64 do
      :ok
    else
      {:error, :invalid_key_length}
    end
  end

  def validate_idempotency_key(_), do: {:error, :invalid_key}
end
