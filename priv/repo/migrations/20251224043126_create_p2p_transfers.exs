defmodule InsurLedger.Repo.Migrations.CreateP2pTransfers do
  use Ecto.Migration

  def change do
    create table(:p2p_transfers, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :intent_id, :binary_id, null: false
      add :ledger_tx_id, :binary_id

      add :status, :string, null: false, default: "committed"

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:p2p_transfers, [:intent_id])
    create index(:p2p_transfers, [:inserted_at])

    execute(
      """
      ALTER TABLE p2p_transfers
      ADD CONSTRAINT p2p_transfers_status_check
      CHECK (status IN ('committed','reversed'));
      """,
      """
      ALTER TABLE p2p_transfers
      DROP CONSTRAINT p2p_transfers_status_check;
      """
    )
  end
end
