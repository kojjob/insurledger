defmodule InsurLedgerWeb.Api.V1.PolicyController do
  @moduledoc """
  Policy controller for the Agent Mobile API.

  Provides endpoints for:
  - Listing agent's policies
  - Getting policy details
  - Creating new policy drafts
  - Updating draft policies
  - Initiating policy payments

  All endpoints require authentication via the AgentAuth plug.
  """

  use InsurLedgerWeb, :controller

  alias InsurLedger.Insurance.{Policies, Insurers}
  alias InsurLedger.Repo

  action_fallback InsurLedgerWeb.Api.FallbackController

  @doc """
  Lists policies for the current agent.

  ## Query Parameters

  - `status` - Filter by status (draft, pending_payment, paid, submitted, active, etc.)
  - `policy_type` - Filter by type (motor, health, life, property, travel)
  - `limit` - Maximum number of results (default: 20, max: 100)
  - `offset` - Number of records to skip (default: 0)

  ## Response

      {
        "success": true,
        "data": {
          "policies": [...],
          "pagination": {
            "limit": 20,
            "offset": 0,
            "total": 45
          }
        }
      }
  """
  def index(conn, params) do
    agent = conn.assigns.current_agent

    opts = [
      limit: parse_limit(params["limit"]),
      offset: parse_offset(params["offset"]),
      status: parse_status(params["status"]),
      policy_type: parse_policy_type(params["policy_type"])
    ]

    policies =
      agent.id
      |> Policies.list_policies_for_agent(opts)
      |> Repo.preload([:insurer])

    total = Policies.count_policies_for_agent(agent.id, Keyword.take(opts, [:status, :policy_type]))

    conn
    |> put_status(:ok)
    |> render(:index,
      policies: policies,
      pagination: %{
        limit: opts[:limit],
        offset: opts[:offset],
        total: total
      }
    )
  end

  @doc """
  Returns details for a specific policy.

  The policy must belong to the current agent.

  ## Response

      {
        "success": true,
        "data": {
          "policy": { ... }
        }
      }
  """
  def show(conn, %{"id" => id}) do
    agent = conn.assigns.current_agent

    with {:ok, policy} <- get_agent_policy(agent, id) do
      policy = Repo.preload(policy, [:insurer, :broker])

      conn
      |> put_status(:ok)
      |> render(:show, policy: policy)
    end
  end

  @doc """
  Creates a new policy draft.

  ## Request Body

      {
        "insurer_id": "...",
        "policy_type": "motor",
        "customer_name": "John Doe",
        "customer_phone": "+233244123456",
        "customer_email": "john@example.com",
        "premium_amount": 100000,
        "sum_insured": 5000000,
        "currency": "GHS",
        "cover_start_date": "2024-02-01",
        "cover_end_date": "2025-01-31",
        "policy_data": {
          "vehicle_registration": "GH-1234-24",
          "vehicle_make": "Toyota",
          "vehicle_model": "Corolla"
        }
      }

  ## Response

      {
        "success": true,
        "message": "Policy draft created successfully",
        "data": {
          "policy": { ... }
        }
      }
  """
  def create(conn, params) do
    agent = conn.assigns.current_agent

    with {:ok, insurer} <- get_insurer(params["insurer_id"]),
         {:ok, policy} <- Policies.create_policy(agent, insurer, policy_params(params)) do
      policy = Repo.preload(policy, [:insurer, :broker])

      conn
      |> put_status(:created)
      |> render(:create, policy: policy, message: "Policy draft created successfully")
    else
      {:error, :agent_cannot_sell} ->
        {:error, :unauthorized, "Your account is not active. You cannot create policies."}

      {:error, :insurer_not_active} ->
        {:error, :unauthorized, "This insurer is not currently accepting policies."}

      {:error, :product_not_supported} ->
        {:error, :unauthorized, "This insurer does not support this policy type."}

      {:error, :insurer_not_found} ->
        {:error, :not_found}

      {:error, changeset} when is_struct(changeset, Ecto.Changeset) ->
        {:error, changeset}

      {:error, reason} ->
        {:error, :internal_error, "Failed to create policy: #{inspect(reason)}"}
    end
  end

  @doc """
  Updates a draft policy.

  Only policies in `draft` status can be updated.

  ## Request Body

  Same fields as create, all optional.

  ## Response

      {
        "success": true,
        "message": "Policy updated successfully",
        "data": {
          "policy": { ... }
        }
      }
  """
  def update(conn, %{"id" => id} = params) do
    agent = conn.assigns.current_agent

    with {:ok, policy} <- get_agent_policy(agent, id),
         :ok <- validate_draft_status(policy),
         {:ok, updated_policy} <- Policies.update_policy(policy, policy_params(params)) do
      updated_policy = Repo.preload(updated_policy, [:insurer, :broker])

      conn
      |> put_status(:ok)
      |> render(:update, policy: updated_policy, message: "Policy updated successfully")
    else
      {:error, :not_draft} ->
        {:error, :unauthorized, "Only draft policies can be updated."}

      {:error, changeset} when is_struct(changeset, Ecto.Changeset) ->
        {:error, changeset}

      other ->
        other
    end
  end

  @doc """
  Initiates payment for a policy.

  Transitions the policy from `draft` to `pending_payment` status.
  In a full implementation, this would also create a Paystack payment.

  ## Response

      {
        "success": true,
        "message": "Payment initiated",
        "data": {
          "policy": { ... },
          "payment": {
            "reference": "...",
            "authorization_url": "https://paystack.com/..."
          }
        }
      }
  """
  def initiate_payment(conn, %{"id" => id}) do
    agent = conn.assigns.current_agent

    with {:ok, policy} <- get_agent_policy(agent, id),
         :ok <- validate_draft_status(policy),
         {:ok, updated_policy} <- Policies.initiate_payment(policy) do
      updated_policy = Repo.preload(updated_policy, [:insurer, :broker])

      # In a full implementation, we would also create a Paystack payment here
      # For now, we return mock payment data
      payment_data = %{
        reference: generate_payment_reference(),
        authorization_url: "https://checkout.paystack.com/mock-reference"
      }

      conn
      |> put_status(:ok)
      |> render(:payment_initiated,
        policy: updated_policy,
        payment: payment_data,
        message: "Payment initiated. Please complete payment."
      )
    else
      {:error, :not_draft} ->
        {:error, :unauthorized, "Only draft policies can be submitted for payment."}

      {:error, changeset} when is_struct(changeset, Ecto.Changeset) ->
        {:error, changeset}

      other ->
        other
    end
  end

  # =============================================================================
  # Private Helpers
  # =============================================================================

  defp get_agent_policy(agent, policy_id) do
    case Policies.get_policy(policy_id) do
      nil ->
        {:error, :not_found}

      policy ->
        if policy.agent_id == agent.id do
          {:ok, policy}
        else
          {:error, :not_found}
        end
    end
  end

  defp get_insurer(nil), do: {:error, :insurer_not_found}

  defp get_insurer(insurer_id) do
    case Insurers.get_insurer(insurer_id) do
      nil -> {:error, :insurer_not_found}
      insurer -> {:ok, insurer}
    end
  end

  defp validate_draft_status(%{status: :draft}), do: :ok
  defp validate_draft_status(_), do: {:error, :not_draft}

  defp policy_params(params) do
    params
    |> Map.take([
      "policy_type",
      "customer_name",
      "customer_phone",
      "customer_email",
      "customer_address",
      "customer_id_type",
      "customer_id_number",
      "premium_amount",
      "sum_insured",
      "currency",
      "cover_start_date",
      "cover_end_date",
      "policy_data"
    ])
    |> Enum.map(fn {k, v} -> {String.to_existing_atom(k), v} end)
    |> Enum.into(%{})
  rescue
    ArgumentError -> %{}
  end

  defp parse_limit(nil), do: 20
  defp parse_limit(limit) when is_binary(limit) do
    case Integer.parse(limit) do
      {n, _} when n > 0 and n <= 100 -> n
      {n, _} when n > 100 -> 100
      _ -> 20
    end
  end
  defp parse_limit(_), do: 20

  defp parse_offset(nil), do: 0
  defp parse_offset(offset) when is_binary(offset) do
    case Integer.parse(offset) do
      {n, _} when n >= 0 -> n
      _ -> 0
    end
  end
  defp parse_offset(_), do: 0

  defp parse_status(nil), do: nil
  defp parse_status(status) when is_binary(status) do
    valid_statuses = Policies.valid_statuses() |> Enum.map(&to_string/1)

    if status in valid_statuses do
      String.to_existing_atom(status)
    else
      nil
    end
  rescue
    ArgumentError -> nil
  end
  defp parse_status(_), do: nil

  defp parse_policy_type(nil), do: nil
  defp parse_policy_type(type) when is_binary(type) do
    valid_types = Policies.valid_policy_types() |> Enum.map(&to_string/1)

    if type in valid_types do
      String.to_existing_atom(type)
    else
      nil
    end
  rescue
    ArgumentError -> nil
  end
  defp parse_policy_type(_), do: nil

  defp generate_payment_reference do
    "INS_#{:crypto.strong_rand_bytes(12) |> Base.url_encode64(padding: false)}"
  end
end
