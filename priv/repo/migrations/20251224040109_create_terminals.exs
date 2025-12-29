defmodule InsurLedger.Repo.Migrations.CreateTerminals do
  use Ecto.Migration

  def change do
    create table(:terminals, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :location_id, references(:locations, type: :binary_id, on_delete: :delete_all), null: false

      add :terminal_id, :string, null: false
      add :name, :string, null: false
      add :terminal_type, :string, null: false

      add :status, :string, null: false, default: "active"
      add :status_reason, :string

      timestamps(type: :utc_datetime)
    end

    create unique_index(:terminals, [:terminal_id])
    create index(:terminals, [:location_id])
    create index(:terminals, [:status])
  end
end
