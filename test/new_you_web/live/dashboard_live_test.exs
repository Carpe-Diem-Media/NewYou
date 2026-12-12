defmodule NewYouWeb.DashboardLiveTest do
  use NewYouWeb.ConnCase, async: true
  import Phoenix.LiveViewTest

  test "filters preview items, exposes details and recovers from a failed preview", %{conn: conn} do
    {:ok, view, _} = live(conn, "/dev/dashboard")
    view |> form("#queue-search", q: "oats") |> render_change()
    assert has_element?(view, "tbody", "Overnight oats")
    refute has_element?(view, "tbody", "Lunch")
    view |> element("tbody button") |> render_click()
    assert has_element?(view, "[role=dialog]", "Overnight oats")
    view |> element("#close-detail") |> render_click()
    refute has_element?(view, "[role=dialog]")
    view |> form("#queue-search", q: "xyz") |> render_change()
    assert has_element?(view, "[role=status]", "No matches")
    view |> element("button", "Error") |> render_click()
    view |> element("button", "Try again") |> render_click()
    assert has_element?(view, "tbody", "Lunch")
  end
end
