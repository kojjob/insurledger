defmodule InsurLedgerWeb.Plugs.RawBodyReader do
  @moduledoc """
  Custom body reader that caches the raw request body.

  This is necessary for webhook signature verification, where we need
  to compute an HMAC signature from the exact raw bytes received.

  Usage in endpoint.ex:
      plug Plug.Parsers,
        parsers: [:json],
        body_reader: {InsurLedgerWeb.Plugs.RawBodyReader, :read_body, []},
        json_decoder: Jason

  Then in your controller:
      raw_body = conn.assigns[:raw_body]
  """

  @doc """
  Reads the request body and stores it in conn.assigns[:raw_body].

  This function is called by Plug.Parsers and must return the body
  in the format expected by the parser.
  """
  def read_body(conn, opts) do
    case Plug.Conn.read_body(conn, opts) do
      {:ok, body, conn} ->
        conn = update_in(conn.assigns[:raw_body], &((&1 || "") <> body))
        {:ok, body, conn}

      {:more, body, conn} ->
        conn = update_in(conn.assigns[:raw_body], &((&1 || "") <> body))
        {:more, body, conn}

      {:error, reason} ->
        {:error, reason}
    end
  end
end
