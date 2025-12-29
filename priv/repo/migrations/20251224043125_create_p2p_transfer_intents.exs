defmodule InsurLedger.Repo.Migrations.CreateP2pTransferIntents do
  use Ecto.Migration

  def change do
    create table(:p2p_transfer_intents, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :from_user_id, :binary_id, null: false
      add :to_user_id, :binary_id, null: false

      add :amount_cents, :integer, null: false
      add :currency, :string, null: false, default: "GHS"
      add :reference, :string
      add :idempotency_key, :string, null: false

      add :status, :string, null: false, default: "initiated"
      add :failure_reason, :string

      timestamps(type: :utc_datetime_usec)
    end

    create index(:p2p_transfer_intents, [:from_user_id])
    create index(:p2p_transfer_intents, [:to_user_id])
    create index(:p2p_transfer_intents, [:inserted_at])

    create unique_index(:p2p_transfer_intents, [:from_user_id, :idempotency_key])

    execute(
      """
      ALTER TABLE p2p_transfer_intents
      ADD CONSTRAINT p2p_transfer_intents_status_check
      CHECK (status IN ('initiated','authorized','committed','failed','canceled','expired'));
      """,
      """
      ALTER TABLE p2p_transfer_intents
      DROP CONSTRAINT p2p_transfer_intents_status_check;
      """
    )
  end
end
