defmodule InsurLedger.Repo.Migrations.CreateP2pProfiles do
  use Ecto.Migration

  def change do
    create table(:p2p_profiles, primary_key: false) do
      add :id, :binary_id, primary_key: true

      # No FK yet (so it works even before Users exist)
      add :user_id, :binary_id, null: false

      add :public_id, :binary_id, null: false
      add :handle, :string
      add :display_name, :string, null: false, default: "User"
      add :qr_version, :integer, null: false, default: 1

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:p2p_profiles, [:user_id])
    create unique_index(:p2p_profiles, [:public_id])
    create unique_index(:p2p_profiles, [:handle])
  end
end
