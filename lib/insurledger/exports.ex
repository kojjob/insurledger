defmodule InsurLedger.Exports do
  @moduledoc """
  Context for generating data exports for merchants.

  Supports exporting:
  - Transactions/Payments to CSV
  - Settlements to CSV
  - Analytics summaries

  All exports support date range filtering and customizable columns.
  """

  import Ecto.Query
  alias InsurLedger.Repo
  alias InsurLedger.MerchantConsole.MerchantPayment
  alias InsurLedger.Settlements.Settlement

  # ============================================================================
  # Transaction Exports
  # ============================================================================

  @doc """
  Exports transactions for a merchant within a date range to CSV format.

  ## Options
    * `:from` - Start date (Date)
    * `:to` - End date (Date)
    * `:status` - Filter by status (atom)
    * `:columns` - List of columns to include (default: all)

  Returns `{:ok, csv_string}` or `{:error, reason}`.
  """
  def export_transactions(merchant_id, opts \\ []) do
    from_date = opts[:from]
    to_date = opts[:to]
    status = opts[:status]
    columns = opts[:columns] || default_transaction_columns()

    query =
      from(p in MerchantPayment,
        where: p.merchant_id == ^merchant_id,
        order_by: [desc: p.inserted_at],
        preload: [:terminal]
      )

    query = apply_date_filter(query, from_date, to_date)
    query = apply_status_filter(query, status)

    payments = Repo.all(query)

    if Enum.empty?(payments) do
      {:ok, generate_csv_header(columns, :transaction)}
    else
      csv = generate_transaction_csv(payments, columns)
      {:ok, csv}
    end
  end

  @doc """
  Returns the count of transactions matching the export criteria.
  """
  def count_exportable_transactions(merchant_id, opts \\ []) do
    from_date = opts[:from]
    to_date = opts[:to]
    status = opts[:status]

    query =
      from(p in MerchantPayment,
        where: p.merchant_id == ^merchant_id,
        select: count(p.id)
      )

    query = apply_date_filter(query, from_date, to_date)
    query = apply_status_filter(query, status)

    Repo.one(query)
  end

  defp default_transaction_columns do
    [:reference, :customer_phone, :amount, :currency, :status, :terminal, :completed_at, :created_at]
  end

  defp generate_transaction_csv(payments, columns) do
    header = generate_csv_header(columns, :transaction)

    rows =
      payments
      |> Enum.map(&transaction_to_row(&1, columns))
      |> Enum.join("\n")

    header <> "\n" <> rows
  end

  defp transaction_to_row(payment, columns) do
    columns
    |> Enum.map(&get_transaction_field(payment, &1))
    |> Enum.map(&escape_csv_field/1)
    |> Enum.join(",")
  end

  defp get_transaction_field(payment, :reference), do: payment.reference
  defp get_transaction_field(payment, :customer_phone), do: payment.customer_phone
  defp get_transaction_field(payment, :amount), do: format_amount(payment.amount)
  defp get_transaction_field(payment, :currency), do: to_string(payment.currency)
  defp get_transaction_field(payment, :status), do: to_string(payment.status)
  defp get_transaction_field(payment, :terminal), do: payment.terminal && payment.terminal.name || "N/A"
  defp get_transaction_field(payment, :completed_at), do: format_datetime(payment.completed_at)
  defp get_transaction_field(payment, :created_at), do: format_datetime(payment.inserted_at)
  defp get_transaction_field(_payment, _field), do: ""

  # ============================================================================
  # Settlement Exports
  # ============================================================================

  @doc """
  Exports settlements for a merchant within a date range to CSV format.

  ## Options
    * `:from` - Start date (Date)
    * `:to` - End date (Date)
    * `:status` - Filter by status (atom)

  Returns `{:ok, csv_string}` or `{:error, reason}`.
  """
  def export_settlements(merchant_id, opts \\ []) do
    from_date = opts[:from]
    to_date = opts[:to]
    status = opts[:status]
    columns = default_settlement_columns()

    query =
      from(s in Settlement,
        where: s.merchant_id == ^merchant_id,
        order_by: [desc: s.inserted_at],
        preload: [:bank_account]
      )

    query = apply_settlement_date_filter(query, from_date, to_date)
    query = apply_settlement_status_filter(query, status)

    settlements = Repo.all(query)

    if Enum.empty?(settlements) do
      {:ok, generate_csv_header(columns, :settlement)}
    else
      csv = generate_settlement_csv(settlements, columns)
      {:ok, csv}
    end
  end

  @doc """
  Returns the count of settlements matching the export criteria.
  """
  def count_exportable_settlements(merchant_id, opts \\ []) do
    from_date = opts[:from]
    to_date = opts[:to]
    status = opts[:status]

    query =
      from(s in Settlement,
        where: s.merchant_id == ^merchant_id,
        select: count(s.id)
      )

    query = apply_settlement_date_filter(query, from_date, to_date)
    query = apply_settlement_status_filter(query, status)

    Repo.one(query)
  end

  defp default_settlement_columns do
    [:id, :gross_amount, :fees_amount, :net_amount, :payment_count, :status, :bank_account, :period_start, :period_end, :completed_at]
  end

  defp generate_settlement_csv(settlements, columns) do
    header = generate_csv_header(columns, :settlement)

    rows =
      settlements
      |> Enum.map(&settlement_to_row(&1, columns))
      |> Enum.join("\n")

    header <> "\n" <> rows
  end

  defp settlement_to_row(settlement, columns) do
    columns
    |> Enum.map(&get_settlement_field(settlement, &1))
    |> Enum.map(&escape_csv_field/1)
    |> Enum.join(",")
  end

  defp get_settlement_field(settlement, :id), do: String.slice(settlement.id, 0..7)
  defp get_settlement_field(settlement, :gross_amount), do: format_amount(settlement.gross_amount)
  defp get_settlement_field(settlement, :fees_amount), do: format_amount(settlement.fees_amount)
  defp get_settlement_field(settlement, :net_amount), do: format_amount(settlement.amount)
  defp get_settlement_field(settlement, :payment_count), do: to_string(settlement.payment_count)
  defp get_settlement_field(settlement, :status), do: to_string(settlement.status)

  defp get_settlement_field(settlement, :bank_account) do
    case settlement.bank_account do
      nil -> "N/A"
      account -> "#{account.bank_name} - #{mask_account(account.account_number)}"
    end
  end

  defp get_settlement_field(settlement, :period_start), do: format_datetime(settlement.period_start)
  defp get_settlement_field(settlement, :period_end), do: format_datetime(settlement.period_end)
  defp get_settlement_field(settlement, :completed_at), do: format_datetime(settlement.completed_at)
  defp get_settlement_field(_settlement, _field), do: ""

  # ============================================================================
  # CSV Helpers
  # ============================================================================

  defp generate_csv_header(columns, type) do
    columns
    |> Enum.map(&column_header(&1, type))
    |> Enum.join(",")
  end

  defp column_header(:reference, :transaction), do: "Reference"
  defp column_header(:customer_phone, :transaction), do: "Customer Phone"
  defp column_header(:amount, _), do: "Amount (GHS)"
  defp column_header(:currency, :transaction), do: "Currency"
  defp column_header(:status, _), do: "Status"
  defp column_header(:terminal, :transaction), do: "Terminal"
  defp column_header(:completed_at, _), do: "Completed At"
  defp column_header(:created_at, :transaction), do: "Created At"
  defp column_header(:id, :settlement), do: "Settlement ID"
  defp column_header(:gross_amount, :settlement), do: "Gross Amount (GHS)"
  defp column_header(:fees_amount, :settlement), do: "Fees (GHS)"
  defp column_header(:net_amount, :settlement), do: "Net Amount (GHS)"
  defp column_header(:payment_count, :settlement), do: "Payment Count"
  defp column_header(:bank_account, :settlement), do: "Bank Account"
  defp column_header(:period_start, :settlement), do: "Period Start"
  defp column_header(:period_end, :settlement), do: "Period End"
  defp column_header(field, _), do: field |> to_string() |> String.capitalize()

  defp escape_csv_field(nil), do: ""
  defp escape_csv_field(value) when is_binary(value) do
    if String.contains?(value, [",", "\"", "\n"]) do
      "\"#{String.replace(value, "\"", "\"\"")}\""
    else
      value
    end
  end
  defp escape_csv_field(value), do: to_string(value)

  # ============================================================================
  # Query Helpers
  # ============================================================================

  defp apply_date_filter(query, nil, nil), do: query

  defp apply_date_filter(query, from_date, nil) do
    from_datetime = DateTime.new!(from_date, ~T[00:00:00], "Etc/UTC")
    from(p in query, where: p.inserted_at >= ^from_datetime)
  end

  defp apply_date_filter(query, nil, to_date) do
    to_datetime = DateTime.new!(to_date, ~T[23:59:59], "Etc/UTC")
    from(p in query, where: p.inserted_at <= ^to_datetime)
  end

  defp apply_date_filter(query, from_date, to_date) do
    from_datetime = DateTime.new!(from_date, ~T[00:00:00], "Etc/UTC")
    to_datetime = DateTime.new!(to_date, ~T[23:59:59], "Etc/UTC")
    from(p in query, where: p.inserted_at >= ^from_datetime and p.inserted_at <= ^to_datetime)
  end

  defp apply_status_filter(query, nil), do: query
  defp apply_status_filter(query, status) do
    from(p in query, where: p.status == ^status)
  end

  defp apply_settlement_date_filter(query, nil, nil), do: query

  defp apply_settlement_date_filter(query, from_date, nil) do
    from_datetime = DateTime.new!(from_date, ~T[00:00:00], "Etc/UTC")
    from(s in query, where: s.inserted_at >= ^from_datetime)
  end

  defp apply_settlement_date_filter(query, nil, to_date) do
    to_datetime = DateTime.new!(to_date, ~T[23:59:59], "Etc/UTC")
    from(s in query, where: s.inserted_at <= ^to_datetime)
  end

  defp apply_settlement_date_filter(query, from_date, to_date) do
    from_datetime = DateTime.new!(from_date, ~T[00:00:00], "Etc/UTC")
    to_datetime = DateTime.new!(to_date, ~T[23:59:59], "Etc/UTC")
    from(s in query, where: s.inserted_at >= ^from_datetime and s.inserted_at <= ^to_datetime)
  end

  defp apply_settlement_status_filter(query, nil), do: query
  defp apply_settlement_status_filter(query, status) do
    from(s in query, where: s.status == ^status)
  end

  # ============================================================================
  # Formatting Helpers
  # ============================================================================

  defp format_amount(nil), do: "0.00"
  defp format_amount(pesewas) when is_integer(pesewas) do
    cedis = pesewas / 100
    :erlang.float_to_binary(cedis, decimals: 2)
  end

  defp format_datetime(nil), do: ""
  defp format_datetime(datetime) do
    Calendar.strftime(datetime, "%Y-%m-%d %H:%M:%S")
  end

  defp mask_account(account_number) when is_binary(account_number) do
    len = String.length(account_number)
    if len > 4 do
      String.duplicate("*", len - 4) <> String.slice(account_number, -4..-1)
    else
      account_number
    end
  end
  defp mask_account(_), do: "N/A"
end
