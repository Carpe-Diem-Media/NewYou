defmodule NewYouWeb.PhotoSectionsTest do
  use ExUnit.Case, async: true
  import Phoenix.LiveViewTest
  alias NewYouWeb.Components.Design.PhotoSections

  defp slot(text), do: %{inner_block: fn _, _ -> text end}

  test "hero takes caller media and heading without empty action regions" do
    html =
      render_component(&PhotoSections.photo_hero/1,
        id: "walk",
        title: "Walk",
        image: "/trail.jpg",
        alt: "Trail",
        heading_level: 1
      )

    dom = LazyHTML.from_fragment(html)
    assert LazyHTML.query(dom, "#walk h1") |> LazyHTML.text() |> String.trim() == "Walk"
    assert Enum.any?(LazyHTML.query(dom, ~s(img[src="/trail.jpg"][alt="Trail"])))
    refute html =~ "photo-hero__actions"
  end

  test "gallery omits empty content and only offers navigation for multiple images" do
    attrs = [id: "places", title: "Places", previous: "Vorige", next: "Volgende"]
    slide = %{src: "/hill.jpg", alt: "Hill", caption: "Day one"}
    assert render_component(&PhotoSections.gallery/1, attrs) |> String.trim() == ""
    one = render_component(&PhotoSections.gallery/1, attrs ++ [slide: [slide]])
    assert one =~ "Day one"
    refute one =~ "<button"

    many =
      render_component(
        &PhotoSections.gallery/1,
        attrs ++ [slide: [slide, %{src: "/sea.jpg", alt: "Sea"}]]
      )

    assert many =~ "Volgende"
    assert Enum.count(LazyHTML.query(LazyHTML.from_fragment(many), "li figure img")) == 2
  end

  test "answers remain available as native disclosures without scripting" do
    item = Map.put(slot("Bring water"), :question, "What should I pack?")
    html = render_component(&PhotoSections.faq/1, id: "packing", title: "Packing", item: [item])
    assert html =~ "Bring water"

    assert LazyHTML.from_fragment(html)
           |> LazyHTML.query("details > summary")
           |> LazyHTML.text()
           |> String.trim() == item.question
  end
end
