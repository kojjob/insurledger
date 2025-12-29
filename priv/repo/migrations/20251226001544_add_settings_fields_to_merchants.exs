defmodule InsurLedger.Repo.Migrations.AddSettingsFieldsToMerchants do
  use Ecto.Migration

  def change do
    alter table(:merchants) do
      add :webhook_url, :string
      add :callback_url, :string
      add :daily_limit, :integer, default: 5_000_000  # GH₵50,000 in pesewas
      add :per_transaction_limit, :integer, default: 500_000  # GH₵5,000 in pesewas
      add :notifications_enabled, :boolean, default: true
      add :email_notifications, :boolean, default: true
      add :sms_notifications, :boolean, default: false
    end
  end
end
