defmodule InsurLedger.Repo.Migrations.AddMissingBrokerColumns do
  use Ecto.Migration

  def change do
    alter table(:brokers) do
      # Additional business information
      add :trading_name, :string
      add :address, :string
      add :license_number, :string

      # Bank account details for payouts
      add :bank_code, :string
      add :bank_account_number, :string
      add :bank_account_name, :string

      # Flexible metadata storage
      add :metadata, :map, default: %{}
    end

    # Rename business_registration_number to registration_number for consistency
    rename table(:brokers), :business_registration_number, to: :registration_number
  end
end
