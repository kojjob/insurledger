defmodule InsurLedger.Insurance.Policy do
  @moduledoc """
  Represents an insurance policy in the InsurLedger platform.

  A policy is created by an agent on behalf of a customer. Each policy:
  - Belongs to an agent who sold it
  - Is underwritten by an insurer
  - Falls under a broker's management
  - Has a defined premium and coverage amount
  - Has commission rates captured at creation time
  - Contains type-specific data (motor, health, life, etc.)

  Policy lifecycle:
  - draft: Initial creation, editable
  - pending_payment: Awaiting customer payment
  - paid: Payment received, ready for submission
  - submitted: Sent to insurer for processing
  - active: Policy is in force
  - expired: Coverage period ended
  - cancelled: Policy cancelled before expiry
  - rejected: Rejected by insurer
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @policy_statuses [:draft, :pending_payment, :paid, :submitted, :active, :expired, :cancelled, :rejected]
  @policy_types [:motor, :health, :life, :property, :travel, :marine, :other]
  @supported_currencies ["GHS", "NGN"]
  @id_types ["national_id", "passport", "drivers_license", "voter_id"]

  schema "policies" do
    # Policy identification
    field :policy_number, :string
    field :quote_reference, :string
    field :internal_reference, :string

    # Policy type and status
    field :policy_type, Ecto.Enum, values: @policy_types
    field :status, Ecto.Enum, values: @policy_statuses, default: :draft
    field :status_reason, :string

    # Customer information
    field :customer_name, :string
    field :customer_phone, :string
    field :customer_email, :string
    field :customer_id_type, :string
    field :customer_id_number, :string
    field :customer_address, :string

    # Premium and coverage amounts (in smallest currency unit: pesewas/kobo)
    field :premium_amount, :integer
    field :sum_insured, :integer
    field :currency, :string, default: "GHS"

    # Coverage period
    field :cover_start_date, :date
    field :cover_end_date, :date

    # Policy-specific data (varies by policy type)
    field :policy_data, :map, default: %{}

    # Commission tracking (snapshot at time of policy creation)
    field :agent_commission_rate, :decimal
    field :broker_commission_rate, :decimal

    # Submission tracking
    field :submitted_at, :utc_datetime
    field :insurer_response, :map
    field :insurer_policy_id, :string

    # Document references
    field :documents, {:array, :map}, default: []

    # Expiry notification tracking
    field :expiry_notified_at, :utc_datetime

    # Relationships
    belongs_to :agent, InsurLedger.Insurance.Agent
    belongs_to :insurer, InsurLedger.Insurance.Insurer
    belongs_to :broker, InsurLedger.Insurance.Broker

    has_many :payments, InsurLedger.Insurance.PolicyPayment
    has_many :commissions, InsurLedger.Insurance.Commission

    timestamps(type: :utc_datetime)
  end

  @doc """
  Changeset for creating a new policy draft.
  """
  def create_changeset(policy, attrs) do
    policy
    |> cast(attrs, [
      :agent_id,
      :insurer_id,
      :broker_id,
      :policy_type,
      :customer_name,
      :customer_phone,
      :customer_email,
      :customer_id_type,
      :customer_id_number,
      :customer_address,
      :premium_amount,
      :sum_insured,
      :currency,
      :cover_start_date,
      :cover_end_date,
      :policy_data,
      :agent_commission_rate,
      :broker_commission_rate,
      :quote_reference
    ])
    |> validate_required([
      :agent_id,
      :insurer_id,
      :broker_id,
      :policy_type,
      :customer_name,
      :customer_phone,
      :premium_amount,
      :sum_insured,
      :currency,
      :cover_start_date,
      :cover_end_date,
      :agent_commission_rate,
      :broker_commission_rate
    ])
    |> validate_inclusion(:currency, @supported_currencies)
    |> validate_inclusion(:policy_type, @policy_types)
    |> validate_inclusion(:customer_id_type, @id_types ++ [nil])
    |> validate_phone(:customer_phone)
    |> validate_email()
    |> validate_amount(:premium_amount)
    |> validate_amount(:sum_insured)
    |> validate_commission_rate(:agent_commission_rate)
    |> validate_commission_rate(:broker_commission_rate)
    |> validate_coverage_dates()
    |> generate_internal_reference()
    |> foreign_key_constraint(:agent_id)
    |> foreign_key_constraint(:insurer_id)
    |> foreign_key_constraint(:broker_id)
    |> unique_constraint(:internal_reference)
    |> unique_constraint(:quote_reference)
  end

  @doc """
  Changeset for updating a draft policy.
  """
  def update_changeset(policy, attrs) do
    if policy.status != :draft do
      policy
      |> change()
      |> add_error(:status, "can only update draft policies")
    else
      policy
      |> cast(attrs, [
        :policy_type,
        :customer_name,
        :customer_phone,
        :customer_email,
        :customer_id_type,
        :customer_id_number,
        :customer_address,
        :premium_amount,
        :sum_insured,
        :cover_start_date,
        :cover_end_date,
        :policy_data,
        :quote_reference
      ])
      |> validate_required([
        :policy_type,
        :customer_name,
        :customer_phone,
        :premium_amount,
        :sum_insured,
        :cover_start_date,
        :cover_end_date
      ])
      |> validate_phone(:customer_phone)
      |> validate_email()
      |> validate_amount(:premium_amount)
      |> validate_amount(:sum_insured)
      |> validate_coverage_dates()
      |> unique_constraint(:quote_reference)
    end
  end

  @doc """
  Changeset for transitioning policy to pending_payment status.
  """
  def pending_payment_changeset(policy) do
    if policy.status != :draft do
      policy
      |> change()
      |> add_error(:status, "can only move to pending_payment from draft")
    else
      change(policy, status: :pending_payment)
    end
  end

  @doc """
  Changeset for marking policy as paid.
  """
  def paid_changeset(policy) do
    if policy.status != :pending_payment do
      policy
      |> change()
      |> add_error(:status, "can only mark as paid from pending_payment")
    else
      change(policy, status: :paid)
    end
  end

  @doc """
  Changeset for submitting policy to insurer.
  """
  def submit_changeset(policy) do
    if policy.status != :paid do
      policy
      |> change()
      |> add_error(:status, "can only submit a paid policy")
    else
      now = DateTime.utc_now() |> DateTime.truncate(:second)
      change(policy, status: :submitted, submitted_at: now)
    end
  end

  @doc """
  Changeset for recording insurer response and activating policy.
  """
  def activate_changeset(policy, attrs) do
    if policy.status != :submitted do
      policy
      |> change()
      |> add_error(:status, "can only activate a submitted policy")
    else
      policy
      |> cast(attrs, [:policy_number, :insurer_policy_id, :insurer_response])
      |> validate_required([:policy_number])
      |> put_change(:status, :active)
      |> unique_constraint(:policy_number)
    end
  end

  @doc """
  Changeset for rejecting a submitted policy.
  """
  def reject_changeset(policy, reason, response \\ %{}) do
    if policy.status != :submitted do
      policy
      |> change()
      |> add_error(:status, "can only reject a submitted policy")
    else
      policy
      |> change(
        status: :rejected,
        status_reason: reason,
        insurer_response: response
      )
    end
  end

  @doc """
  Changeset for cancelling a policy.
  """
  def cancel_changeset(policy, reason) do
    if policy.status in [:expired, :cancelled, :rejected] do
      policy
      |> change()
      |> add_error(:status, "cannot cancel a #{policy.status} policy")
    else
      change(policy, status: :cancelled, status_reason: reason)
    end
  end

  @doc """
  Changeset for marking policy as expired.
  """
  def expire_changeset(policy) do
    if policy.status != :active do
      policy
      |> change()
      |> add_error(:status, "can only expire an active policy")
    else
      change(policy, status: :expired)
    end
  end

  @doc """
  Changeset for adding documents to a policy.
  """
  def add_document_changeset(policy, document) when is_map(document) do
    documents = policy.documents ++ [document]
    change(policy, documents: documents)
  end

  @doc """
  Changeset for updating expiry notification timestamp.
  """
  def expiry_notified_changeset(policy) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)
    change(policy, expiry_notified_at: now)
  end

  @doc """
  Returns true if policy is in a terminal state.
  """
  def terminal?(%__MODULE__{status: status}) when status in [:expired, :cancelled, :rejected], do: true
  def terminal?(_), do: false

  @doc """
  Returns true if policy can be edited.
  """
  def editable?(%__MODULE__{status: :draft}), do: true
  def editable?(_), do: false

  @doc """
  Returns true if policy is currently providing coverage.
  """
  def active?(%__MODULE__{status: :active}), do: true
  def active?(_), do: false

  @doc """
  Returns true if policy payment is pending.
  """
  def awaiting_payment?(%__MODULE__{status: :pending_payment}), do: true
  def awaiting_payment?(_), do: false

  @doc """
  Returns the coverage duration in days.
  """
  def coverage_days(%__MODULE__{cover_start_date: start_date, cover_end_date: end_date}) do
    Date.diff(end_date, start_date)
  end

  @doc """
  Returns the list of valid policy types.
  """
  def valid_policy_types, do: @policy_types

  @doc """
  Returns the list of valid statuses.
  """
  def valid_statuses, do: @policy_statuses

  # Private helpers

  @ghana_phone_regex ~r/^\+233[0-9]{9}$/
  @nigeria_phone_regex ~r/^\+234[0-9]{10}$/

  defp validate_phone(changeset, field) do
    phone = get_change(changeset, field)

    if is_nil(phone) do
      changeset
    else
      if Regex.match?(@ghana_phone_regex, phone) or Regex.match?(@nigeria_phone_regex, phone) do
        changeset
      else
        add_error(changeset, field, "is not a valid Ghana or Nigeria phone number")
      end
    end
  end

  defp validate_email(changeset) do
    email = get_change(changeset, :customer_email)

    if is_nil(email) do
      changeset
    else
      validate_format(changeset, :customer_email, ~r/@/, message: "must be a valid email")
    end
  end

  defp validate_amount(changeset, field) do
    amount = get_change(changeset, field)

    if is_nil(amount) do
      changeset
    else
      if amount > 0 do
        changeset
      else
        add_error(changeset, field, "must be greater than 0")
      end
    end
  end

  defp validate_commission_rate(changeset, field) do
    rate = get_change(changeset, field)

    if is_nil(rate) do
      changeset
    else
      changeset
      |> validate_number(field,
        greater_than_or_equal_to: 0,
        less_than_or_equal_to: 100,
        message: "must be between 0 and 100"
      )
    end
  end

  defp validate_coverage_dates(changeset) do
    start_date = get_field(changeset, :cover_start_date)
    end_date = get_field(changeset, :cover_end_date)

    cond do
      is_nil(start_date) or is_nil(end_date) ->
        changeset

      Date.compare(end_date, start_date) != :gt ->
        add_error(changeset, :cover_end_date, "must be after start date")

      true ->
        changeset
    end
  end

  defp generate_internal_reference(changeset) do
    if get_change(changeset, :internal_reference) do
      changeset
    else
      # Generate unique internal reference: POL-YYYYMMDD-XXXXX
      date = Date.utc_today() |> Date.to_iso8601(:basic)
      random = :crypto.strong_rand_bytes(4) |> Base.encode16()
      reference = "POL-#{date}-#{random}"
      put_change(changeset, :internal_reference, reference)
    end
  end
end
