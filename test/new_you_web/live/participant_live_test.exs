defmodule NewYouWeb.ParticipantLiveTest do
  use NewYouWeb.ConnCase, async: true
  import Phoenix.LiveViewTest

  test "a direct visit renders the current English document title", %{conn: conn} do
    html = conn |> get("/dev/participant/health") |> html_response(200)
    document = LazyHTML.from_document(html)
    assert document |> LazyHTML.query("html") |> LazyHTML.attribute("lang") == ["en"]
    assert html =~ ~r/<title[^>]*>Health profile<\/title>/
  end

  test "tracking survives navigation and a language change only in this preview", %{conn: conn} do
    {:ok, view, _} = live(conn, "/dev/participant")
    view |> element("nav a", "Track") |> render_click()
    assert page_title(view) == "Track"
    view |> element("#water-add") |> render_click()
    assert has_element?(view, "#water", "3")
    view |> element("nav a", "Today") |> render_click()
    assert has_element?(view, "#water", "3")
    view |> element("button", "Afrikaans") |> render_click()
    assert page_title(view) == "Vandag"
    assert has_element?(view, "[lang=af] h1", "Vandag")
    view |> element("nav a", "My week") |> render_click()

    assert has_element?(
             view,
             ~s(#dashboard-preview[data-live-socket="/dev/design-system/live"][data-live-url="/dev/participant/week"]),
             "Voorbeelddata"
           )

    view |> element("button", "Dinsdag") |> render_click()
    view |> element("button", "Inkopielys") |> render_click()
    assert has_element?(view, "dialog", "Hawermout")
    {:ok, fresh, _} = live(conn, "/dev/participant")
    assert has_element?(fresh, "#water", "2")
  end
end
