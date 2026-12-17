defmodule NewYouWeb.OperationsLiveTest do
  use NewYouWeb.ConnCase, async: true
  import Phoenix.LiveViewTest

  test "nutrition team can inspect a food reference and close its drawer", %{conn: conn} do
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
    refute has_element?(view, "dialog")
  end

  test "care navigation and All teams expose the appropriate destinations", %{conn: conn} do
    {:ok, view, _} = live(conn, "/dev/operations")

    view |> element("button", "Care team") |> render_click()
    assert has_element?(view, "nav a", "Professional care")
    refute has_element?(view, "nav a", "Food library")

    view |> element("nav a", "Professional care") |> render_click()
    assert_patch(view, "/dev/operations/care")
    assert has_element?(view, "h1", "Professional care")

    view |> element("button", "All teams") |> render_click()

    for title <- [
          "Command centre",
          "Participants",
          "Health profiles",
          "Food library",
          "Recipe Studio",
          "Nutrition Studio",
          "Plan Studio",
          "Safety",
          "Professional care"
        ] do
      assert has_element?(view, "nav a", title)
    end
  end

  test "Needs attention keeps unresolved plans and excludes delivered plans", %{conn: conn} do
    {:ok, view, _} = live(conn, "/dev/operations/plans")

    for label <- ["All", "Needs attention"] do
      assert has_element?(view, ~s(#queue-search button[type="button"]), label)
    end

    assert has_element?(view, "tbody", "Delivered")
    view |> element("button", "Needs attention") |> render_click()
    assert has_element?(view, "tbody", "Awaiting intake")
    assert has_element?(view, "tbody", "Safety hold")
    refute has_element?(view, "tbody", "Delivered")

    view |> form("#queue-search", q: "Lee") |> render_change()
    assert has_element?(view, "tbody", "Lee Adams")
    refute has_element?(view, "tbody", "Awaiting intake")

    view |> form("#queue-search", q: "Mia") |> render_change()
    assert has_element?(view, "[role=status]", "No matches. Try a different search or filter.")
    refute has_element?(view, "tbody")
    view |> element("#queue-search button", "All") |> render_click()
    assert has_element?(view, "tbody", "Delivered")
  end

  test "navigation resets search, filter, and open detail", %{conn: conn} do
    {:ok, view, _} = live(conn, "/dev/operations/plans")

    view |> element("button", "Needs attention") |> render_click()
    view |> form("#queue-search", q: "Lee") |> render_change()
    view |> element("tbody button", "Lee Adams") |> render_click()
    assert has_element?(view, "dialog", "Safety review pending")

    view |> element("nav a", "Command centre") |> render_click()
    assert_patch(view, "/dev/operations")
    assert has_element?(view, "#queue-search input[value='']")
    assert has_element?(view, "#queue-search button[aria-pressed='true']", "All")
    refute has_element?(view, "#queue-search button[aria-pressed='true']", "Needs attention")
    refute has_element?(view, "dialog")
    assert has_element?(view, "tbody", "Care requests")
  end
end
