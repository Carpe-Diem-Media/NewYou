defmodule NewYouWeb.DashboardLiveTest do
  use NewYouWeb.ConnCase, async: true
  import Phoenix.LiveViewTest

  test "the shared shell leaves transport and navigation to its caller" do
    html =
      render_component(&NewYouWeb.Dashboard.shell/1,
        workspace: "Workspace",
        title: "Overview",
        links: [{"Overview", "hero-home", "/overview"}, {"Library", "hero-book-open", "/library"}],
        inner_block: []
      )

    assert html =~ ~s(href="/library")
    refute html =~ "data-phx-link"
    refute html =~ "data-live-socket"
    refute html =~ "data-live-url"
    refute html =~ "Demo data"
    refute html =~ "/dev/"
  end

  test "only the example selects the sessionless transport and labels its data", %{conn: conn} do
    {:ok, view, _} = live(conn, "/dev/dashboard?proof=discard")

    assert has_element?(
             view,
             ~s(#dashboard-preview[data-live-socket="/dev/design-system/live"][data-live-url="/dev/dashboard"]),
             "Demo data"
           )

    assert has_element?(view, ~s(nav a[aria-current="page"]), "Dashboard")
    view |> element("button", "Loading") |> render_click()
    assert has_element?(view, "[role=status]", "Loading recipes")
    assert has_element?(view, ~s(button[aria-pressed="true"]), "Loading")
    refute has_element?(view, "tbody")
  end

  test "the dashboard links to the editable library and back", %{conn: conn} do
    {:ok, dashboard, _} = live(conn, "/dev/dashboard")
    assert has_element?(dashboard, ~s(nav a[href="/dev/frames"]), "Layout library")

    {:ok, library, _} = live(conn, "/dev/frames")
    assert has_element?(library, ~s(header a[href="/dev/dashboard"]), "Dashboard")
    assert has_element?(library, ~s(button[data-frame="home"][data-category="Pages"]))
    assert has_element?(library, ~s(button[data-frame="success_bravo"][data-category="States"]))
    assert has_element?(library, ~s(iframe[src="/dev/frames/preview"]))
  end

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
