defmodule InsurLedger.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application
  import Cachex.Spec

  @impl true
  def start(_type, _args) do
    children = [
      InsurLedgerWeb.Telemetry,
      InsurLedger.Repo,
      {DNSCluster, query: Application.get_env(:insurledger, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: InsurLedger.PubSub},

      # Cachex v4 - ETS-backed caching for 1M+ user scale
      # Terminal cache: Hot path for QR payment lookups (100K entries max)
      Supervisor.child_spec(
        {Cachex,
         name: :insurledger_terminals,
         hooks: [
           hook(module: Cachex.Stats),
           hook(module: Cachex.Limit.Scheduled, args: {100_000, [reclaim: 0.1], []})
         ]},
        id: :insurledger_terminals_cache
      ),
      # Session cache: Fast authentication checks (500K entries max)
      Supervisor.child_spec(
        {Cachex,
         name: :insurledger_sessions,
         hooks: [
           hook(module: Cachex.Stats),
           hook(module: Cachex.Limit.Scheduled, args: {500_000, [reclaim: 0.1], []})
         ]},
        id: :insurledger_sessions_cache
      ),

      # Oban - Background job processing (must start after Repo)
      {Oban, Application.fetch_env!(:insurledger, Oban)},
      # Start to serve requests, typically the last entry
      InsurLedgerWeb.Endpoint
    ]

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: InsurLedger.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    InsurLedgerWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
