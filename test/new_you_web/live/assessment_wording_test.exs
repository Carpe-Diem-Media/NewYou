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

  def fixture do
    one = CandidatePackage.neutral(3)
    two = Enum.reduce(~w(questions en af), one, fn k, p -> put_in(p, [k, "q2"], p[k]["q1"]) end)

    package =
      two
      |> Map.replace!("scored", ~w(q2 q1))
      |> put_in(["en", "q2", "text"], "Choose a shape")
      |> put_in(["af", "q2", "text"], "Kies 'n vorm")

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
