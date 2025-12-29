defmodule InsurLedger.TestMocks do
  @moduledoc """
  Mox mock definitions for testing external integrations.

  This module defines mock modules for external services used in tests.
  """

  # Define HTTP client mock
  Mox.defmock(InsurLedger.HttpClientMock, for: InsurLedger.HttpClient)
end
