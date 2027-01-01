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

  @routes [
    {"/dev/participant", "Today", "Vandag"},
    {"/dev/participant/week", "My week", "My week"},
    {"/dev/participant/track", "Track", "Teken aan"},
    {"/dev/participant/progress", "Progress", "Vordering"},
    {"/dev/participant/health", "Health profile", "Gesondheidsprofiel"},
    {"/dev/participant/care", "My care", "My sorg"}
  ]

  test "all six direct and connected pages expose the exact localized title and sample boundary",
       %{conn: conn} do
    for {path, en, _af} <- @routes do
      html = conn |> get(path) |> html_response(200)
      document = LazyHTML.from_document(html)
      assert document |> LazyHTML.query("html") |> LazyHTML.attribute("lang") == ["en"]
      assert Regex.match?(~r/<title[^>]*>#{Regex.escape(en)}<\/title>/, html)
    end

    {:ok, view, _} = live(conn, "/dev/participant")

    for {path, en, _af} <- @routes do
      visit(view, path)
      assert page_title(view) == en
      assert has_element?(view, "#desk[lang=en] h1", en)
      assert has_element?(view, ".desk__badge", "Demo data")
      assert has_element?(view, ~s(nav a[href="#{path}"][aria-current=page]))
      assert has_element?(view, ~s(#dashboard-preview[data-live-url="#{path}"]))
      assert has_element?(view, "main#workspace")
    end

    view |> element("button[phx-click=language]") |> render_click()

    for {path, _en, af} <- @routes do
      visit(view, path)
      assert page_title(view) == af
      assert has_element?(view, "#desk[lang=af] h1", af)
      assert has_element?(view, ".desk__badge", "Voorbeelddata")
      assert has_element?(view, ~s(nav a[href="#{path}"][aria-current=page]))
      assert has_element?(view, ~s(#dashboard-preview[data-live-url="#{path}"]))
    end

    assert has_element?(view, "#participant-care", "Slegs fiktiewe sorggeskiedenis")
  end

  test "sample interactions preserve the current menu and reset on a new mount", %{conn: conn} do
    {:ok, view, _} = live(conn, "/dev/participant")
    assert has_element?(view, "#workspace h2", "Chicken and avocado bowl")
    view |> element("[phx-click=style]") |> render_click()
    assert has_element?(view, ".desk__steps", "Set out your lunch container.")
    assert has_element?(view, "#workspace h2", "Chicken and avocado bowl")

    view |> element("[phx-value-detail=meal]") |> render_click()
    assert has_element?(view, "dialog", "120 g roasted chicken breast")
    refute has_element?(view, "dialog[phx-mounted]")
    view |> element("#close-detail") |> render_click()
    refute has_element?(view, "dialog")
    view |> element("#water-add") |> render_click()
    assert has_element?(view, "#water", "3 × 250 ml")

    visit(view, "/dev/participant/week")
    view |> element("[phx-value-day='1']") |> render_click()
    assert has_element?(view, "button[phx-value-day='1'][aria-pressed=true]")
    assert has_element?(view, "#participant-menu li:nth-child(2) p", "Lentil and tomato salad")
    view |> element("[phx-click=preference]") |> render_click()
    assert has_element?(view, "[phx-click=preference][aria-pressed=true]")
    assert has_element?(view, "[role=status]", "Your current meals stay the same")
    assert has_element?(view, "#participant-menu li:nth-child(2) p", "Lentil and tomato salad")

    view |> element("[phx-value-detail=shopping]") |> render_click()
    assert has_element?(view, ~s(dialog[phx-mounted*="ignore_attrs"]))
    view |> element("dialog input[phx-value-item='0']") |> render_click()
    assert has_element?(view, "dialog input[phx-value-item='0'][checked]")
    view |> element("#close-detail") |> render_click()
    view |> element("[phx-value-detail=shopping]") |> render_click()
    assert has_element?(view, "dialog input[phx-value-item='0'][checked]")
    visit(view, "/dev/participant/track")
    refute has_element?(view, "dialog")
    assert has_element?(view, "#water", "3 × 250 ml")

    for energy <- ~w(low steady high) do
      assert has_element?(
               view,
               ~s(button[type=button][phx-click=energy][value="#{energy}"][phx-value-value="#{energy}"])
             )
    end

    view |> element("[phx-value-value=high]") |> render_click()
    assert has_element?(view, "[phx-value-value=high][aria-pressed=true]")
    refute has_element?(view, "[phx-value-value=low][aria-pressed=true]")
    view |> element("[phx-value-detail=journal]") |> render_click()
    assert has_element?(view, "dialog", "Private sample only")
    refute has_element?(view, "dialog[phx-mounted]")
    refute has_element?(view, "dialog input")
    refute has_element?(view, "dialog textarea")

    visit(view, "/dev/participant/progress")
    refute has_element?(view, "dialog")
    assert has_element?(view, "#participant-progress-note", "Illustrative history only")
    assert has_element?(view, "#workspace .desk__panel", "5 / 7")
    assert has_element?(view, "#workspace .desk__panel", "7 h")
    view |> element("[phx-click=period]") |> render_click()
    assert has_element?(view, "#workspace h2", "30 days")
    assert has_element?(view, "#workspace .desk__panel", "21 / 30")
    assert has_element?(view, "#workspace .desk__panel", "7.5 h")

    visit(view, "/dev/participant/health")
    assert has_element?(view, "#participant-health", "Sample profile only")
    assert has_element?(view, "#participant-health details summary", "Measurements")
    assert has_element?(view, "#participant-health", "Unverified")
    refute has_element?(view, "#participant-health input")
    refute has_element?(view, "#participant-health form")
    visit(view, "/dev/participant/care")

    assert has_element?(
             view,
             "#participant-care",
             "Nothing has been shared with a real professional"
           )

    assert has_element?(view, "#participant-care", "No further action needed")
    assert has_element?(view, "#participant-care", "Your private journal is excluded")
    refute has_element?(view, "#participant-care button")
    refute render(view) =~ "Preparing lunch early made my afternoon easier."

    # Unknown and out-of-screen events cannot open drawers or alter another page.
    render_click(view, "open", %{"detail" => "journal"})
    render_click(view, "water", %{"change" => "add"})
    render_click(view, "day", %{"day" => "6"})
    render_click(view, "check", %{"item" => "0"})
    render_click(view, "unexpected")
    refute has_element?(view, "dialog")
    assert page_title(view) == "My care"
    visit(view, "/dev/participant/week")
    assert has_element?(view, "[phx-value-day='1'][aria-pressed=true]")
    visit(view, "/dev/participant")
    assert has_element?(view, "#water", "3 × 250 ml")

    for _ <- 1..4, do: render_click(view, "water", %{"change" => "remove"})
    assert has_element?(view, "#water", "0 × 250 ml")
    refute has_element?(view, "[phx-value-change=remove]")

    {:ok, fresh, _} = live(conn, "/dev/participant")
    assert has_element?(fresh, "#water", "2 × 250 ml")
    assert has_element?(fresh, "button[phx-click=style]", "Show steps")
    visit(fresh, "/dev/participant/week")
    assert has_element?(fresh, "[phx-value-day='0'][aria-pressed=true]")
    assert has_element?(fresh, "[phx-click=preference][aria-pressed=false]")
    fresh |> element("[phx-value-detail=shopping]") |> render_click()
    refute has_element?(fresh, "dialog input[checked]")
  end

  defp visit(view, path),
    do: view |> element(~s(nav a[href="#{path}"])) |> render_click()
end
