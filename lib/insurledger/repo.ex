defmodule InsurLedger.Repo do
  use Ecto.Repo,
    otp_app: :insurledger,
    adapter: Ecto.Adapters.Postgres
end
