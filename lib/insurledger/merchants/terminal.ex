defmodule InsurLedger.Merchants.Terminal do
  @moduledoc """
  Represents a payment acceptance point at a merchant location.

  A terminal is a specific device or endpoint that accepts payments. Types:
  - static_qr: A printed QR code that customers scan to pay
  - dynamic_qr: An electronic display showing amount-specific QR codes
  - pos: A Point of Sale device with dynamic QR capability

  Each terminal:
  - Belongs to a single location
  - Has a unique terminal_id for transaction tracking
  - Can be independently activated/suspended

  Terminal statuses:
  - active: Terminal is operational
  - inactive: Terminal is disabled (e.g., device removed)
  - suspended: Terminal is blocked (e.g., fraud investigation)
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @terminal_types [:static_qr, :dynamic_qr, :pos]
  @terminal_statuses [:active, :inactive, :suspended]

  schema "terminals" do
    field :terminal_id, :string
    field :name, :string
    field :terminal_type, Ecto.Enum, values: @terminal_types

    field :status, Ecto.Enum, values: @terminal_statuses, default: :active
    field :status_reason, :string

    belongs_to :location, InsurLedger.Merchants.Location

    timestamps(type: :utc_datetime)
  end

  @doc """
  Changeset for creating a new terminal.
  """
  def create_changeset(terminal, location, attrs) do
    terminal
    |> cast(attrs, [:name, :terminal_type])
    |> validate_required([:name, :terminal_type])
    |> validate_inclusion(:terminal_type, @terminal_types)
    |> generate_terminal_id()
    |> put_change(:location_id, location.id)
    |> foreign_key_constraint(:location_id)
    |> unique_constraint(:terminal_id)
  end

  @doc """
  Changeset for updating terminal details.
  """
  def update_changeset(terminal, attrs) do
    terminal
    |> cast(attrs, [:name])
    |> validate_required([:name])
  end

  @doc """
  Changeset for deactivating a terminal.
  """
  def deactivate_changeset(terminal) do
    change(terminal, status: :inactive)
  end

  @doc """
  Changeset for activating a terminal.
  """
  def activate_changeset(terminal) do
    change(terminal, status: :active, status_reason: nil)
  end

  @doc """
  Changeset for suspending a terminal.
  """
  def suspend_changeset(terminal, reason) do
    change(terminal, status: :suspended, status_reason: reason)
  end

  @doc """
  Returns true if terminal can accept payments.
  """
  def can_accept_payments?(%__MODULE__{status: :active}), do: true
  def can_accept_payments?(_), do: false

  # Private helpers

  defp generate_terminal_id(changeset) do
    if get_change(changeset, :terminal_id) do
      changeset
    else
      id = "TRM#{:crypto.strong_rand_bytes(6) |> Base.encode16()}"
      put_change(changeset, :terminal_id, id)
    end
  end
end
