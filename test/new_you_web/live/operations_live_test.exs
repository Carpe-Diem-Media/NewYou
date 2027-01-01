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

    assert has_element?(view, "#queue-search input[data-preview-search]")
    refute has_element?(view, "#queue-search input[name]")
    refute has_element?(view, "#queue-search[phx-change], #queue-search[phx-submit]")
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

    assert has_element?(view, "[data-preview-no-matches][hidden]")
    view |> element("#queue-search button", "All") |> render_click()
    assert has_element?(view, "tbody", "Delivered")
  end

  test "navigation resets search, filter, and open detail", %{conn: conn} do
    {:ok, view, _} = live(conn, "/dev/operations/plans")

    view |> element("button", "Needs attention") |> render_click()
    view |> element("tbody button", "Lee Adams") |> render_click()
    assert has_element?(view, "dialog", "Safety review pending")

    view |> element("nav a", "Command centre") |> render_click()
    assert_patch(view, "/dev/operations")
    assert has_element?(view, "#queue-search input[data-preview-search][value='']")
    assert has_element?(view, "#queue-search button[aria-pressed='true']", "All")
    refute has_element?(view, "#queue-search button[aria-pressed='true']", "Needs attention")
    refute has_element?(view, "dialog")
    assert has_element?(view, "tbody", "Care requests")
  end

  test "centre shows only the selected sample team's queue and puts the All overview afterwards",
       %{
         conn: conn
       } do
    {:ok, view, _} = live(conn, "/dev/operations")

    assert_centre_queue(view, "All-teams", ~w(intake plans care))

    assert has_element?(
             view,
             "#workspace > .desk__split + .desk__split .desk__grid",
             "Delivered this week"
           )

    assert has_element?(view, "#workspace figure figcaption", "Plans delivered this week")

    view |> element("button", "Nutrition team") |> render_click()
    assert_patch(view, "/dev/operations")
    assert_centre_queue(view, "Nutrition-team", ~w(plans))
    refute has_element?(view, "#workspace .desk__grid, #workspace figure")

    view |> element("button", "Care team") |> render_click()
    assert_patch(view, "/dev/operations")
    assert_centre_queue(view, "Care-team", ~w(intake care))
    refute has_element?(view, "#workspace .desk__grid, #workspace figure")

    view |> element("button", "All teams") |> render_click()
    assert_patch(view, "/dev/operations")
    assert_centre_queue(view, "All-teams", ~w(intake plans care))
    assert has_element?(view, "#workspace .desk__grid", "Waiting for confirmation")
    assert has_element?(view, "#workspace figure figcaption", "Plans delivered this week")
  end

  test "team changes clear context and centre inspection rejects a fixture outside the current queue",
       %{
         conn: conn
       } do
    {:ok, view, _} = live(conn, "/dev/operations")

    view |> element("button", "Nutrition team") |> render_click()
    assert_patch(view, "/dev/operations")

    assert has_element?(view, "#queue-search input[data-preview-search][value='']")
    refute has_element?(view, "#queue-search input[name], #queue-search[phx-change]")

    view |> element("#queue-search button", "Needs attention") |> render_click()
    assert has_element?(view, "#queue-search button[aria-pressed='true']", "Needs attention")
    assert_centre_queue(view, "Nutrition-team", ~w(plans))

    view |> element(~s(tbody button[phx-value-id="plans"])) |> render_click()
    assert has_element?(view, "dialog", "Recheck catalogue fit before generation")

    render_click(view, "inspect", %{"id" => "care"})
    refute has_element?(view, "dialog")
    view |> element(~s(tbody button[phx-value-id="plans"])) |> render_click()
    assert has_element?(view, "dialog")

    view |> element("button", "Care team") |> render_click()
    assert_patch(view, "/dev/operations")
    refute has_element?(view, "dialog")
    assert_centre_queue(view, "Care-team", ~w(intake care))
    assert has_element?(view, "#queue-search input[data-preview-search][value='']")
    assert has_element?(view, "#queue-search button[aria-pressed='true']", "All")
    assert has_element?(view, "[data-preview-no-matches][hidden]")

    render_click(view, "inspect", %{"id" => "plans"})
    refute has_element?(view, "dialog")
    view |> element(~s(tbody button[phx-value-id="care"])) |> render_click()
    assert has_element?(view, "dialog", "Check scope and availability")
  end

  defp assert_centre_queue(view, team, ids) do
    results = "#operations-results-centre-#{team}"
    assert has_element?(view, results, "Work queue")

    for id <- ~w(intake plans care) do
      assert has_element?(view, ~s(#{results} tbody button[phx-value-id="#{id}"])) ==
               id in ids
    end
  end
end
