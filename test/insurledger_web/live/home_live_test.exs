defmodule InsurLedgerWeb.HomeLiveTest do
  use InsurLedgerWeb.ConnCase
  import Phoenix.LiveViewTest

  test "GET /", %{conn: conn} do
    conn = get(conn, ~p"/")
    assert html_response(conn, 200) =~ "InsurLedger"
    assert html_response(conn, 200) =~ "Ghana's Smart Payment Layer"
    assert html_response(conn, 200) =~ "Ghana"
  end

  test "interactive simulator flow", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/simulator")

    assert render(view) =~ "Ready to Scan"

    # Click the button and check the immediate response
    html = view
           |> element("button", "Initialize Scan")
           |> render_click()

    assert html =~ "Detecting Payload"

    # Check that we are now in the scanning state
    assert render(view) =~ "DECRYPTING_OIDC_PACKET"
  end
end
