defmodule InsurLedger.Repo.Migrations.CreateInsurers do
  use Ecto.Migration

  def change do
    # Insurer status enum
    execute(
      "CREATE TYPE insurer_status AS ENUM ('active', 'inactive', 'maintenance')",
      "DROP TYPE insurer_status"
    )

    create table(:insurers, primary_key: false) do
      add :id, :binary_id, primary_key: true

      # Insurer identification
      add :name, :string, null: false
      add :code, :string, null: false
      add :short_name, :string

      # Country/market
      add :country, :string, null: false, default: "GH"

      # Status
      add :status, :insurer_status, null: false, default: "active"

      # API integration configuration
      add :api_endpoint, :string
      add :api_type, :string, default: "SOAP"
      add :api_version, :string
      add :api_credentials, :map, default: %{}

      # Supported product types (e.g., ["motor", "health", "life", "property"])
      add :supported_products, {:array, :string}, null: false, default: []

      # Commission structure per product type
      # e.g., %{"motor" => %{"agent" => 15, "broker" => 5}, "health" => %{"agent" => 10, "broker" => 3}}
      add :commission_structure, :map, null: false, default: %{}

      # Contact information
      add :contact_name, :string
      add :contact_email, :string
      add :contact_phone, :string

      # Business information
      add :license_number, :string
      add :address, :text

      # Integration settings
      add :webhook_url, :string
      add :sandbox_mode, :boolean, null: false, default: false
      add :auto_submit_policies, :boolean, null: false, default: false

      timestamps(type: :utc_datetime)
    end

    # Insurer code must be unique
    create unique_index(:insurers, [:code])

    # Name should be unique within a country
    create unique_index(:insurers, [:name, :country])

    # Index for country-based queries
    create index(:insurers, [:country])

    # Index for status queries
    create index(:insurers, [:status])

    # GIN index for supported_products array queries
    execute(
      "CREATE INDEX insurers_supported_products_idx ON insurers USING GIN (supported_products)",
      "DROP INDEX insurers_supported_products_idx"
    )
  end
end
