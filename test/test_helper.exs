ExUnit.start()
Ecto.Adapters.SQL.Sandbox.mode(InsurLedger.Repo, :manual)

# Configure Mox for HTTP client mocking
Application.put_env(:insurledger, :http_client, InsurLedger.HttpClientMock)
