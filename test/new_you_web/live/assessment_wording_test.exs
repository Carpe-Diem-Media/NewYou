defmodule NewYouWeb.AssessmentWordingTest do
  use NewYouWeb.ConnCase, async: true
  import Phoenix.LiveViewTest
  alias NewYou.Temperament.{AssessmentDraft, CandidatePackage}
  alias NewYouWeb.AssessmentWording

  defmodule Host do
    use Phoenix.LiveView, log: false
    alias NewYouWeb.{AssessmentWording, Dashboard}

    @impl true
    def mount(_, _, socket),
      do: {:ok, assign(socket, draft: NewYouWeb.AssessmentWordingTest.fixture(), error: nil)}

    @impl true
    def render(assigns) do
      ~H"""
      <Dashboard.shell workspace="Test" title="Editor" links={[]} language="af">
        <AssessmentWording.editor
          id="editor"
          draft={@draft}
          language="af"
          on_edit="edit-wording"
          error={@error}
        />
      </Dashboard.shell>
      """
    end

    @impl true
    def handle_event("edit-wording", params, socket) do
      case AssessmentWording.edit(socket.assigns.draft, params) do
        {:ok, draft} -> {:noreply, assign(socket, draft: draft, error: nil)}
        {:error, reason} -> {:noreply, assign(socket, error: reason)}
      end
    end
  end

  def fixture, do: fork(package())

  defp package do
    one = CandidatePackage.neutral(3)
    two = Enum.reduce(~w(questions en af), one, fn k, p -> put_in(p, [k, "q2"], p[k]["q1"]) end)

    two
    |> Map.replace!("scored", ~w(q2 q1))
    |> put_in(["en", "q2", "text"], "Choose a shape")
    |> put_in(["af", "q2", "text"], "Kies 'n vorm")
  end

  defp fork(package) do
    {:ok, digest} = CandidatePackage.validate(package)
    {:ok, draft} = AssessmentDraft.fork(package, %{version: 3, digest: digest})
    draft
  end

  test "the dashboard test host previews exact bilingual wording in the supplied question order",
       %{conn: conn} do
    {:ok, view, html} = live_isolated(conn, Host)

    assert ["q2", "q1"] ==
             html
             |> LazyHTML.from_fragment()
             |> LazyHTML.query("[data-question]")
             |> LazyHTML.attribute("data-question")

    assert has_element?(view, ~s([data-question="q2"] [data-preview="en"]), "Choose a shape")
    assert has_element?(view, ~s([data-question="q2"] [data-preview="af"]), "Kies 'n vorm")

    assert has_element?(
             view,
             ~s([data-question="q1"] [data-preview="af"] [data-option="o2"]),
             "Twee"
           )

    refute has_element?(view, "a[href*='publish'], button[name='publish']")
  end

  test "applying a wording edit by question and option identity changes only local text", %{
    conn: conn
  } do
    {:ok, view, _} = live_isolated(conn, Host)

    view
    |> form(~s([data-question="q1"] form), %{
      "wording" => %{
        "en" => %{"text" => "Choose a colour", "options" => %{"o2" => "Amber"}},
        "af" => %{"text" => "Kies 'n kleur", "options" => %{"o2" => "Amberbruin"}}
      }
    })
    |> render_submit()

    assert has_element?(view, ~s([data-question="q1"] [data-preview="en"]), "Choose a colour")

    assert has_element?(
             view,
             ~s([data-question="q1"] [data-preview="af"] [data-option="o2"]),
             "Amberbruin"
           )

    assert has_element?(view, ~s([data-question="q2"] [data-preview="en"]), "Choose a shape")
    assert has_element?(view, ~s([data-question="q1"] input[name="wording[revision]"][value="1"]))
    refute has_element?(view, "[role=alert]")

    # Submitting exactly the displayed values is a no-op.
    view |> form(~s([data-question="q1"] form)) |> render_submit()
    assert has_element?(view, ~s([data-question="q1"] input[name="wording[revision]"][value="1"]))
  end

  test "stale, invalid and misidentified proposals never replace the accepted preview", %{
    conn: conn
  } do
    {:ok, view, _} = live_isolated(conn, Host)
    selector = ~s([data-question="q1"] form)
    view |> form(selector, %{"wording" => %{"en" => %{"text" => "Accepted"}}}) |> render_submit()

    for {invalid, expected_error} <- [
          {%{"revision" => "0"}, "Die konsep het verander."},
          {%{"af" => %{"text" => ""}}, "Die wysiging is nie toegepas nie."},
          {%{"question" => "missing"}, "Die wysiging is nie toegepas nie."}
        ] do
      view |> form(selector) |> render_submit(%{"wording" => invalid})
      assert has_element?(view, "[role=alert]", expected_error)
      assert has_element?(view, ~s([data-question="q1"] [data-preview="en"]), "Accepted")
      assert has_element?(view, ~s([data-question="q1"] [data-preview="af"]), "Toets")

      assert has_element?(
               view,
               ~s([data-question="q1"] input[name="wording[revision]"][value="1"])
             )
    end
  end

  test "the accepted source and every non-wording field are immutable through this adapter" do
    draft = fixture()
    snapshot = AssessmentDraft.snapshot(draft)

    row = fn locale ->
      variant = snapshot.form[locale]["q1"]

      %{
        "text" => variant["text"],
        "options" => Map.new(variant["options"], fn {id, v} -> {id, v["text"]} end)
      }
    end

    good = %{"revision" => "0", "question" => "q1", "en" => row.("en"), "af" => row.("af")}
    assert {:ok, identical} = AssessmentWording.edit(draft, %{"wording" => good})
    assert identical === draft

    for broken <- [
          Map.delete(good, "af"),
          put_in(good, ["af", "options", "unexpected"], "x"),
          update_in(good, ["en", "options"], &Map.delete(&1, "o4")),
          Map.put(good, "mapping", "a"),
          put_in(good, ["af", "text"], 1)
        ] do
      assert {:error, :invalid_draft} = AssessmentWording.edit(draft, %{"wording" => broken})
    end

    assert {:ok, changed} =
             AssessmentWording.edit(draft, %{
               "wording" => put_in(good, ["af", "options", "o2"], "Nuut")
             })

    assert AssessmentDraft.snapshot(changed) == %{
             revision: 1,
             form: put_in(snapshot.form, ["af", "q1", "options", "o2", "text"], "Nuut")
           }

    assert AssessmentDraft.snapshot(draft) == snapshot
  end

  @tag :tmp_dir
  test "submitting rendered multiline wording preserves every untouched byte", %{tmp_dir: dir} do
    source =
      package()
      |> put_in(["en", "q1", "text"], "\nFirst\r\nsecond")
      |> put_in(["af", "q1", "text"], "Eerste\rtweede")
      |> put_in(["en", "q1", "options", "o1", "text"], "Café\nblue")
      |> put_in(["af", "q1", "options", "o1", "text"], "Hoër\r\nblou")

    draft = fork(source)

    html =
      render_component(&AssessmentWording.editor/1,
        id: "editor",
        draft: draft,
        language: "af",
        on_edit: "edit-wording"
      )

    if System.get_env("WELL369_BROWSER_PROOF") == "1" do
      [noop, edit, wire_noop, wire_edit] = browser_submissions(html, dir)
      assert_round_trip(draft, noop, edit, "\n")
      assert_round_trip(draft, wire_noop, wire_edit, "\r\n")
    end

    form = html |> LazyHTML.from_fragment() |> LazyHTML.query(~s([data-question="q1"] form))

    params =
      for control <- LazyHTML.query(form, "input, textarea") do
        [name] = LazyHTML.attribute(control, "name")
        value = List.first(LazyHTML.attribute(control, "value")) || LazyHTML.text(control)
        {name, value}
      end
      |> URI.encode_query()
      |> Plug.Conn.Query.decode()

    proposal = put_in(params, ["wording", "af", "options", "o2"], "Ander\nkeuse")
    assert_round_trip(draft, params, proposal, "\n")
  end

  defp assert_round_trip(draft, params, proposal, eol) do
    wording = params["wording"]
    assert wording["en"]["text"] == "#{eol}First#{eol}second"
    assert wording["af"]["text"] == "Eerste#{eol}tweede"
    assert wording["en"]["options"]["o1"] == "Café#{eol}blue"
    assert wording["af"]["options"]["o1"] == "Hoër#{eol}blou"
    assert {:ok, ^draft} = AssessmentWording.edit(draft, params)
    assert {:ok, changed} = AssessmentWording.edit(draft, proposal)

    expected_form =
      put_in(
        AssessmentDraft.snapshot(draft).form,
        ["af", "q1", "options", "o2", "text"],
        "Ander#{eol}keuse"
      )

    assert changed == %{draft | form: expected_form, revision: 1}
  end

  defp browser_submissions(html, dir) do
    path = Path.join(dir, "wording.html")

    File.write!(path, [
      "<!doctype html><meta charset=utf-8>",
      html,
      ~S"""
      <output id="submissions"></output>
      <script type="module">
        const form = document.querySelector('[data-question="q1"] form')
        const noop = new FormData(form)
        form.elements.namedItem('wording[af][options][o2]').value = 'Ander\nkeuse'
        const edit = new FormData(form)
        const wire = data => new Response(data).formData()
        const entries = [noop, edit, await wire(noop), await wire(edit)]
        document.querySelector('#submissions').textContent =
          JSON.stringify(entries.map(data => new URLSearchParams(data).toString()))
      </script>
      """
    ])

    {dom, 0} =
      System.cmd(System.get_env("CHROME_PATH", "google-chrome"), [
        "--headless",
        "--disable-background-networking",
        "--no-first-run",
        "--user-data-dir=#{Path.join(dir, "chrome")}",
        "--virtual-time-budget=3000",
        "--dump-dom",
        "file://" <> Path.expand(path)
      ])

    dom
    |> LazyHTML.from_document()
    |> LazyHTML.query("#submissions")
    |> LazyHTML.text()
    |> Jason.decode!()
    |> Enum.map(&Plug.Conn.Query.decode/1)
  end

  test "an empty accepted draft contains no write controls or invented question" do
    draft = fixture()

    {:ok, empty} =
      AssessmentDraft.save(draft, 0, %{
        "scored" => [],
        "questions" => %{},
        "en" => %{},
        "af" => %{}
      })

    for {language, notice} <- [
          {"en", "No questions in this draft."},
          {"af", "Daar is geen vrae in hierdie konsep nie."}
        ] do
      html =
        render_component(&AssessmentWording.editor/1,
          id: "empty",
          draft: empty,
          language: language,
          on_edit: "edit-wording"
        )

      assert html =~ notice
      refute html =~ "<form"
      refute html =~ "data-question"
    end
  end
end
