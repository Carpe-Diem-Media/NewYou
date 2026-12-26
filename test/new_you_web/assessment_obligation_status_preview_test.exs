defmodule NewYouWeb.AssessmentObligationStatusPreviewTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias NewYouWeb.AssessmentObligationStatusPreview

  @copy %{
    "en" => %{
      label: "Assessment recovery status",
      pending: "Waiting to be processed.",
      unknown: "The outcome hasn’t been confirmed.",
      exhausted: "Still unresolved. The attempt limit has been reached."
    },
    "af" => %{
      label: "Herstelstatus van assessering",
      pending: "Wag om verwerk te word.",
      unknown: "Die uitkoms is nog nie bevestig nie.",
      exhausted: "Nog nie opgelos nie. Die maksimum aantal pogings is bereik."
    }
  }

  test "the three fictional unresolved states have distinct exact EN/AF detail" do
    for {language, copy} <- @copy, state <- [:pending, :unknown, :exhausted] do
      dom = render_status(%{locale: language, state: state}) |> LazyHTML.from_fragment()
      surface = "div[data-surface=panel][lang='#{language}'] dl"
      assert text(dom, "#{surface} > dt") == [copy.label]
      assert text(dom, "#{surface} > dd") == [Map.fetch!(copy, state)]
    end
  end

  test "the full visible status consists only of the supplied fixture caption and status" do
    for {language, copy} <- @copy, state <- [:pending, :unknown, :exhausted] do
      dom = render_status(%{locale: language, state: state}) |> LazyHTML.from_fragment()
      expected = copy.label <> " " <> Map.fetch!(copy, state)

      assert String.split(LazyHTML.text(dom, separator: " ")) == String.split(expected)

      elements = LazyHTML.query(dom, "*")
      assert LazyHTML.tag(elements) == ["div", "dl", "dt", "dd"]

      attribute_names =
        for attrs <- LazyHTML.attributes(elements) do
          attrs |> Enum.map(&elem(&1, 0)) |> Enum.sort()
        end

      assert attribute_names == [
               ["class", "data-surface", "lang", "phx-r"],
               ["class", "phx-r"],
               ["class"],
               []
             ]

      panel = LazyHTML.query(dom, "div")
      assert LazyHTML.attribute(panel, "data-surface") == ["panel"]
      assert LazyHTML.attribute(panel, "lang") == [language]
      assert LazyHTML.attribute(panel, "phx-r") == [""]
      assert LazyHTML.attribute(LazyHTML.query(dom, "dl"), "phx-r") == [""]
    end
  end

  test "missing or unsupported locale or state neither discloses input nor looks successful" do
    for attrs <- [
          %{state: :pending},
          %{locale: "en"},
          %{locale: "af-ZA", state: :pending},
          %{locale: "en", state: :complete},
          %{locale: "af", state: :delivered},
          %{locale: "af", state: "<fictional-input>"}
        ] do
      assert String.trim(render_status(attrs)) == ""
    end
  end

  test "the detail exposes no action, identifier, supplied detail, or assertion of delivery" do
    for language <- Map.keys(@copy), state <- [:pending, :unknown, :exhausted] do
      rendered = render_status(%{locale: language, state: state, fixture_only: "<not-status>"})
      refute rendered =~ "not-status"

      assert [] =
               rendered
               |> LazyHTML.from_fragment()
               |> LazyHTML.query(
                 "a, button, form, input, script, [href], [id], [phx-click], [role=alert], [tabindex]"
               )
               |> Enum.to_list()
    end
  end

  defp render_status(attrs),
    do: render_component(&AssessmentObligationStatusPreview.preview/1, attrs)

  defp text(dom, selector) do
    dom |> LazyHTML.query(selector) |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))
  end
end
