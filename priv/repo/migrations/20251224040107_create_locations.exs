defmodule InsurLedger.Repo.Migrations.CreateLocations do
  use Ecto.Migration

  def change do
    create table(:locations, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :merchant_id, references(:merchants, type: :binary_id, on_delete: :delete_all), null: false

      add :name, :string, null: false
      add :address, :string, null: false
      add :city, :string
      add :region, :string

      # GPS coordinates for location-based features
      add :latitude, :decimal, precision: 10, scale: 6
      add :longitude, :decimal, precision: 10, scale: 6

      add :status, :string, null: false, default: "active"

      timestamps(type: :utc_datetime)
    end

    create index(:locations, [:merchant_id])
    create index(:locations, [:status])

    # Constraint for valid latitude range (-90 to 90)
    create constraint(:locations, :valid_latitude,
      check: "latitude IS NULL OR (latitude >= -90 AND latitude <= 90)"
    )

    # Constraint for valid longitude range (-180 to 180)
    create constraint(:locations, :valid_longitude,
      check: "longitude IS NULL OR (longitude >= -180 AND longitude <= 180)"
    )
  end
end
