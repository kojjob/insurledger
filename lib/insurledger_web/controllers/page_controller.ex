defmodule InsurLedgerWeb.PageController do
  use InsurLedgerWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
