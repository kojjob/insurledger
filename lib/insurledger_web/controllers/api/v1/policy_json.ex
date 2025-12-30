defmodule InsurLedgerWeb.Api.V1.PolicyJSON do
  @moduledoc """
  JSON rendering for Policy API responses.
  """

  alias InsurLedger.Insurance.Policy
  alias InsurLedger.Insurance.Insurer

  @doc """
  Renders various policy response templates.

  ## Supported templates:
  - `"index.json"` - List of policies with pagination
  - `"show.json"` - Single policy detail
  - `"create.json"` - Newly created policy response
  - `"update.json"` - Updated policy response
  - `"payment_initiated.json"` - Payment initiation response
  """
  def render(template, assigns)

  def render("index.json", %{policies: policies, pagination: pagination}) do
    %{
      success: true,
      data: %{
        policies: Enum.map(policies, &render_policy_summary/1),
        pagination: pagination
      }
    }
  end

  def render("show.json", %{policy: policy}) do
    %{
      success: true,
      data: %{
        policy: render_policy_full(policy)
      }
    }
  end

  def render("create.json", %{policy: policy, message: message}) do
    %{
      success: true,
      message: message,
      data: %{
        policy: render_policy_full(policy)
      }
    }
  end

  def render("update.json", %{policy: policy, message: message}) do
    %{
      success: true,
      message: message,
      data: %{
        policy: render_policy_full(policy)
      }
    }
  end

  def render("payment_initiated.json", %{policy: policy, payment: payment, message: message}) do
    %{
      success: true,
      message: message,
      data: %{
        policy: render_policy_full(policy),
        payment: %{
          reference: payment.reference,
          authorization_url: payment.authorization_url
        }
      }
    }
  end

  # =============================================================================
  # Private Helpers
  # =============================================================================

  defp render_policy_summary(%Policy{} = policy) do
    %{
      id: policy.id,
      policy_number: policy.policy_number,
      policy_type: policy.policy_type,
      status: policy.status,
      customer_name: policy.customer_name,
      premium_amount: policy.premium_amount,
      premium_formatted: format_currency(policy.premium_amount, policy.currency),
      currency: policy.currency,
      cover_start_date: policy.cover_start_date,
      cover_end_date: policy.cover_end_date,
      insurer_name: get_insurer_name(policy),
      inserted_at: policy.inserted_at
    }
  end

  defp render_policy_full(%Policy{} = policy) do
    %{
      id: policy.id,
      policy_number: policy.policy_number,
      policy_type: policy.policy_type,
      status: policy.status,
      status_display: humanize_status(policy.status),
      # Customer details
      customer_name: policy.customer_name,
      customer_phone: policy.customer_phone,
      customer_email: policy.customer_email,
      customer_address: policy.customer_address,
      customer_id_type: policy.customer_id_type,
      customer_id_number: policy.customer_id_number,
      # Financial details
      premium_amount: policy.premium_amount,
      premium_formatted: format_currency(policy.premium_amount, policy.currency),
      sum_insured: policy.sum_insured,
      sum_insured_formatted: format_currency(policy.sum_insured, policy.currency),
      currency: policy.currency,
      # Coverage details
      cover_start_date: policy.cover_start_date,
      cover_end_date: policy.cover_end_date,
      cover_duration_days: calculate_cover_duration(policy),
      # Policy-specific data
      policy_data: policy.policy_data || %{},
      # Relationships
      insurer: render_insurer(policy.insurer),
      broker: render_broker(policy.broker),
      # Metadata
      can_edit: policy.status == :draft,
      can_pay: policy.status == :draft,
      inserted_at: policy.inserted_at,
      updated_at: policy.updated_at
    }
  end

  defp render_insurer(nil), do: nil

  defp render_insurer(%Insurer{} = insurer) do
    %{
      id: insurer.id,
      name: insurer.name,
      code: insurer.code,
      country: insurer.country,
      supported_products: insurer.supported_products
    }
  end

  defp render_broker(nil), do: nil

  defp render_broker(broker) do
    %{
      id: broker.id,
      broker_code: broker.broker_code,
      business_name: broker.business_name
    }
  end

  defp get_insurer_name(%{insurer: %{name: name}}) when is_binary(name), do: name
  defp get_insurer_name(_), do: nil

  defp humanize_status(:draft), do: "Draft"
  defp humanize_status(:pending_payment), do: "Pending Payment"
  defp humanize_status(:paid), do: "Paid"
  defp humanize_status(:submitted), do: "Submitted to Insurer"
  defp humanize_status(:active), do: "Active"
  defp humanize_status(:expired), do: "Expired"
  defp humanize_status(:cancelled), do: "Cancelled"
  defp humanize_status(:rejected), do: "Rejected"
  defp humanize_status(status), do: to_string(status) |> String.capitalize()

  defp calculate_cover_duration(%{cover_start_date: start_date, cover_end_date: end_date})
       when not is_nil(start_date) and not is_nil(end_date) do
    Date.diff(end_date, start_date)
  end

  defp calculate_cover_duration(_), do: nil

  defp format_currency(amount, "NGN") when is_integer(amount) do
    format_naira(amount)
  end

  defp format_currency(amount, _currency) when is_integer(amount) do
    format_cedis(amount)
  end

  defp format_currency(_, _), do: "GH₵0.00"

  # Format pesewas to GH₵
  defp format_cedis(amount) do
    major = div(amount, 100)
    minor = rem(amount, 100)

    formatted =
      major
      |> Integer.to_string()
      |> add_thousand_separators()

    "GH₵#{formatted}.#{String.pad_leading(Integer.to_string(minor), 2, "0")}"
  end

  # Format kobo to ₦
  defp format_naira(amount) do
    major = div(amount, 100)
    minor = rem(amount, 100)

    formatted =
      major
      |> Integer.to_string()
      |> add_thousand_separators()

    "₦#{formatted}.#{String.pad_leading(Integer.to_string(minor), 2, "0")}"
  end

  defp add_thousand_separators(str) do
    str
    |> String.graphemes()
    |> Enum.reverse()
    |> Enum.chunk_every(3)
    |> Enum.join(",")
    |> String.reverse()
  end
end
