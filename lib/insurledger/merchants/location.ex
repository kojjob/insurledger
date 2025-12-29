defmodule InsurLedger.Merchants.Location do
  @moduledoc """
  Represents a physical location where a merchant accepts payments.

  A location is a specific store or branch of a merchant. Each location:
  - Belongs to a single merchant
  - Can have multiple terminals (payment acceptance points)
  - Has GPS coordinates for location-based features
  - Has its own status independent of the merchant

  Location statuses:
  - active: Location is operational
  - inactive: Location is temporarily closed or disabled
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @location_statuses [:active, :inactive]

  schema "locations" do
    field :name, :string
    field :address, :string
    field :city, :string
    field :region, :string

    field :latitude, :decimal
    field :longitude, :decimal

    field :status, Ecto.Enum, values: @location_statuses, default: :active

    belongs_to :merchant, InsurLedger.Merchants.Merchant

    has_many :terminals, InsurLedger.Merchants.Terminal

    timestamps(type: :utc_datetime)
  end

  @doc """
  Generic changeset for location - useful for fixtures and seeds.

  Expects `merchant_id` in attrs when creating new locations.
  For production code, prefer `create_changeset/3` which enforces parent struct.
  """
  def changeset(location, attrs) do
    location
    |> cast(attrs, [:name, :address, :city, :region, :latitude, :longitude, :merchant_id, :status])
    |> validate_required([:name, :address, :merchant_id])
    |> validate_latitude()
    |> validate_longitude()
    |> foreign_key_constraint(:merchant_id)
  end

  @doc """
  Changeset for creating a new location.

  This is the preferred method for production code as it enforces
  the parent merchant relationship.
  """
  def create_changeset(location, merchant, attrs) do
    location
    |> cast(attrs, [:name, :address, :city, :region, :latitude, :longitude])
    |> validate_required([:name, :address])
    |> validate_latitude()
    |> validate_longitude()
    |> put_change(:merchant_id, merchant.id)
    |> foreign_key_constraint(:merchant_id)
  end

  @doc """
  Changeset for updating location details.
  """
  def update_changeset(location, attrs) do
    location
    |> cast(attrs, [:name, :address, :city, :region, :latitude, :longitude])
    |> validate_required([:name, :address])
    |> validate_latitude()
    |> validate_longitude()
  end

  @doc """
  Changeset for deactivating a location.
  """
  def deactivate_changeset(location) do
    change(location, status: :inactive)
  end

  @doc """
  Changeset for reactivating a location.
  """
  def activate_changeset(location) do
    change(location, status: :active)
  end

  @doc """
  Returns true if location can accept payments.
  """
  def can_accept_payments?(%__MODULE__{status: :active}), do: true
  def can_accept_payments?(_), do: false

  # Private helpers

  defp validate_latitude(changeset) do
    lat = get_change(changeset, :latitude)

    cond do
      is_nil(lat) ->
        changeset

      is_number(lat) and lat >= -90 and lat <= 90 ->
        changeset

      is_struct(lat, Decimal) ->
        lat_float = Decimal.to_float(lat)
        if lat_float >= -90 and lat_float <= 90 do
          changeset
        else
          add_error(changeset, :latitude, "must be between -90 and 90")
        end

      true ->
        add_error(changeset, :latitude, "must be between -90 and 90")
    end
  end

  defp validate_longitude(changeset) do
    lon = get_change(changeset, :longitude)

    cond do
      is_nil(lon) ->
        changeset

      is_number(lon) and lon >= -180 and lon <= 180 ->
        changeset

      is_struct(lon, Decimal) ->
        lon_float = Decimal.to_float(lon)
        if lon_float >= -180 and lon_float <= 180 do
          changeset
        else
          add_error(changeset, :longitude, "must be between -180 and 180")
        end

      true ->
        add_error(changeset, :longitude, "must be between -180 and 180")
    end
  end
end
