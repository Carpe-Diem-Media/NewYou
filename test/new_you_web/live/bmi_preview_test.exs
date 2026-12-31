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
end
