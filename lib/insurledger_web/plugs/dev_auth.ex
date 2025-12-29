defmodule InsurLedgerWeb.Plugs.DevAuth do
  @moduledoc """
  Development authentication plug.

  Extracts user_id from X-User-Id header for API development.
  In production, replace with real authentication (JWT, OAuth, etc.).
  """
  import Plug.Conn

  alias InsurLedger.Accounts

  def init(opts), do: opts

  def call(conn, _opts) do
    case get_req_header(conn, "x-user-id") do
      [user_id] when byte_size(user_id) > 0 ->
        case Accounts.get_user(user_id) do
          %InsurLedger.Accounts.User{} = user ->
            conn
            |> assign(:current_user_id, user_id)
            |> assign(:current_user, user)

          nil ->
            conn
            |> put_status(:unauthorized)
            |> Phoenix.Controller.json(%{
              success: false,
              error: %{
                code: "unauthorized",
                message: "User not found"
              }
            })
            |> halt()
        end

      _ ->
        conn
        |> put_status(:unauthorized)
        |> Phoenix.Controller.json(%{
          success: false,
          error: %{
            code: "unauthorized",
            message: "Unauthorized - X-User-Id header required"
          }
        })
        |> halt()
    end
  end
end
