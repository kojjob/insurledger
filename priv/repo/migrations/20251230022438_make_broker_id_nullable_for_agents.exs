defmodule InsurLedger.Repo.Migrations.MakeBrokerIdNullableForAgents do
  use Ecto.Migration

  def change do
    alter table(:agents) do
      modify :broker_id, references(:brokers, type: :binary_id, on_delete: :restrict),
        null: true,
        from: references(:brokers, type: :binary_id, on_delete: :restrict)
    end
  end
end
