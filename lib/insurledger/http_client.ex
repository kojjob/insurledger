defmodule InsurLedger.HttpClient do
  @moduledoc """
  HTTP client behaviour for external API calls.

  This module defines the contract for HTTP operations and provides
  a default implementation using Req. It's designed to be mockable
  for testing purposes.

  ## Usage

  The client can be configured via application config:

      config :insurledger, :http_client, InsurLedger.HttpClient

  Or swapped for a mock in tests:

      config :insurledger, :http_client, InsurLedger.HttpClientMock
  """

  @doc """
  Performs an HTTP GET request.

  ## Parameters
    - `url` - The URL to request
    - `headers` - List of request headers as tuples

  ## Returns
    - `{:ok, %{status: status, body: body}}` on success
    - `{:error, reason}` on failure
  """
  @callback get(url :: String.t(), headers :: list()) ::
              {:ok, %{status: integer(), body: map() | binary()}} | {:error, term()}

  @doc """
  Performs an HTTP POST request.

  ## Parameters
    - `url` - The URL to request
    - `body` - The request body (will be JSON encoded)
    - `headers` - List of request headers as tuples

  ## Returns
    - `{:ok, %{status: status, body: body}}` on success
    - `{:error, reason}` on failure
  """
  @callback post(url :: String.t(), body :: binary() | map(), headers :: list()) ::
              {:ok, %{status: integer(), body: map() | binary()}} | {:error, term()}

  @doc """
  Returns the configured HTTP client module.
  """
  def client do
    Application.get_env(:insurledger, :http_client, __MODULE__)
  end

  @doc """
  Performs an HTTP GET request using the configured client.
  """
  def get(url, headers \\ []) do
    do_get(url, headers)
  end

  @doc """
  Performs an HTTP POST request using the configured client.
  """
  def post(url, body, headers \\ []) do
    do_post(url, body, headers)
  end

  # Default implementation using Req
  defp do_get(url, headers) do
    case Req.get(url, headers: headers) do
      {:ok, %Req.Response{status: status, body: body}} ->
        {:ok, %{status: status, body: body}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp do_post(url, body, headers) do
    case Req.post(url, body: body, headers: headers) do
      {:ok, %Req.Response{status: status, body: body}} ->
        {:ok, %{status: status, body: body}}

      {:error, reason} ->
        {:error, reason}
    end
  end
end
