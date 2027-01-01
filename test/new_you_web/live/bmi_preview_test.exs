defmodule NewYouWeb.BmiPreviewTest do
  use NewYouWeb.ConnCase, async: true
  import Phoenix.LiveViewTest

  test "Progress and Health profiles share a local-only sample calculator", %{conn: conn} do
    for {path, container} <- [
          {"/dev/frames/preview", "#participant-progress"},
          {"/dev/operations/health", "#dashboard-preview"}
        ] do
      {:ok, view, _} = live(conn, path)
      calculator = container <> " [phx-hook=BmiPreview]"
      assert has_element?(view, calculator, "BMI")
      assert has_element?(view, calculator <> " input[inputmode=decimal]")
      refute has_element?(view, calculator <> " [phx-change], " <> calculator <> " [phx-submit]")
      assert has_element?(view, calculator <> " [role=status]")
      assert has_element?(view, calculator <> " [lang=af]", "Bereken")
    end
  end

  test "staff can inspect the formula and leave the calculator behind", %{conn: conn} do
    {:ok, view, _} = live(conn, "/dev/operations/health")
    assert has_element?(view, "[phx-hook=BmiPreview]", "BMI v1")
    assert has_element?(view, "[phx-hook=BmiPreview]", "kg ÷ m²")
    view |> element("nav a", "Participants") |> render_click()
    refute has_element?(view, "[phx-hook=BmiPreview]")
  end

  test "team changes and forbidden same-view Health patches keep BMI within Health", %{conn: conn} do
    {:ok, view, _} = live(conn, "/dev/operations")
    refute has_element?(view, "#bmi-preview")
    assert has_element?(view, "#workspace figure figcaption", "Plans delivered this week")
    assert_centre_queue(view, "All-teams", ~w(intake plans care))

    view |> element("button", "Care team") |> render_click()
    assert_patch(view, "/dev/operations")
    assert_centre_queue(view, "Care-team", ~w(intake care))
    refute has_element?(view, "#workspace .desk__grid, #workspace figure, #bmi-preview")
    view |> element("nav a", "Health profiles") |> render_click()
    assert_patch(view, "/dev/operations/health")
    assert has_element?(view, "#workspace > .desk__split > section + #bmi-preview", "BMI v1")
    refute has_element?(view, "#workspace .desk__grid, #workspace figure")

    view |> element("button", "Nutrition team") |> render_click()
    assert_patch(view, "/dev/operations")
    assert_centre_queue(view, "Nutrition-team", ~w(plans))
    refute has_element?(view, "nav a", "Health profiles")
    refute has_element?(view, "#workspace .desk__grid, #workspace figure, #bmi-preview, dialog")

    render_patch(view, "/dev/operations/health")
    assert_patch(view, "/dev/operations")
    assert_centre_queue(view, "Nutrition-team", ~w(plans))
    refute has_element?(view, "#workspace .desk__grid, #workspace figure, #bmi-preview, dialog")

    view |> element("button", "Care team") |> render_click()
    assert_patch(view, "/dev/operations")
    view |> element("nav a", "Health profiles") |> render_click()
    assert_patch(view, "/dev/operations/health")
    assert has_element?(view, "#bmi-preview", "BMI v1")
  end

  defp assert_centre_queue(view, team, ids) do
    results = "#operations-results-centre-#{team}"
    assert has_element?(view, results, "Work queue")

    for id <- ~w(intake plans care) do
      assert has_element?(view, ~s(#{results} tbody button[phx-value-id="#{id}"])) == id in ids
    end
  end
end
