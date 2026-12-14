defmodule NewYouWeb.OperationsLiveTest do
  use NewYouWeb.ConnCase, async: true
  import Phoenix.LiveViewTest

  test "changes the workspace view, then opens the relevant food evidence", %{conn: conn} do
    {:ok, view, _} = live(conn, "/dev/operations")
    view |> element("button", "Nutrition team") |> render_click()
    refute has_element?(view, "nav a", "Professional care")
    view |> element("nav a", "Food library") |> render_click()
    assert_patch(view, "/dev/operations/food")

    assert has_element?(
             view,
             ~s(#dashboard-preview[data-live-socket="/dev/design-system/live"][data-live-url="/dev/operations/food"]),
             "Demo data"
           )

    view |> form("#queue-search", q: "avocado") |> render_change()
    refute has_element?(view, "tbody", "Chicken")
    view |> element("tbody button", "Avocado") |> render_click()
    assert has_element?(view, "dialog", "100 g")
    assert has_element?(view, "dialog", "14.66")
    view |> element("#close-detail") |> render_click()
    view |> element("nav a", "Plan Studio") |> render_click()
    assert has_element?(view, "tbody", "Awaiting intake")
    view |> element("button", "Needs attention") |> render_click()
    refute has_element?(view, "tbody", "Delivered")
  end
end
