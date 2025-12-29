defmodule InsurLedgerWeb.PageControllerTest do
  use InsurLedgerWeb.ConnCase

  test "GET /", %{conn: conn} do
    conn = get(conn, ~p"/")
    # Check for core branding elements (handles HTML entity encoding)
    assert html_response(conn, 200) =~ "InsurLedger"
    assert html_response(conn, 200) =~ "Real-time QR"
    assert html_response(conn, 200) =~ "Ghana"
  end
end
