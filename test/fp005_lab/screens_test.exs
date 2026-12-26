defmodule FP005Lab.ScreensTest do
  use ExUnit.Case, async: true

  defp view(overrides \\ %{}) do
    Map.merge(
      %{
        role: :participant,
        locale: :en,
        unit: :kj,
        token: "test-token",
        message: nil,
        status: :intake,
        days: [],
        entries: 0,
        revision: 0,
        published: false
      },
      overrides
    )
  end

  test "participant journey uses localized, token-bound forms" do
    html = FP005Lab.Screens.render(view())
    assert html =~ "Your sample plan"
    assert html =~ ~s(name="choice")
    assert html =~ ~s(value="intake")
    assert html =~ ~s(value="test-token")
    assert html =~ ~s(lang="en")
    af = FP005Lab.Screens.render(view(%{locale: :af, status: :ready}))
    assert af =~ "Jou voorbeeldplan"
    assert af =~ "Skep plan"
    assert af =~ ~s(lang="af")
  end

  test "only a complete wellness choice offers acknowledgement and a deadline" do
    for locale <- [:en, :af] do
      wellness = view(%{status: :wellness, locale: locale})
      gift = FP005Lab.Screens.render(Map.put(wellness, :bundle, true))
      assert gift =~ ~s(value="retain")
      refute gift =~ ~s(value="refund")
      refute gift =~ ~s(value="acknowledge")
      refute gift =~ "336"

      own = FP005Lab.Screens.render(Map.put(wellness, :bundle, false))
      assert own =~ ~s(value="retain")
      assert own =~ ~s(value="refund")
      assert own =~ ~s(value="acknowledge")
      assert own =~ "336"
    end
  end

  test "unfinished generation preserves the unused remedy without a second generation control" do
    for status <- [:generating, :delayed, :generation_error, :unfulfillable],
        locale <- [:en, :af] do
      html = FP005Lab.Screens.render(view(%{status: status, locale: locale}))
      assert html =~ ~s(value="refund")
      refute html =~ ~s(value="generate")
      refute html =~ ~s(value="activate")

      if status == :delayed,
        do: assert(html =~ if(locale == :en, do: "delayed", else: "vertraag"))
    end
  end

  test "escapes supplied content and shows active controls and meals" do
    html =
      FP005Lab.Screens.render(
        view(%{
          status: :active,
          message: "<script>alert(1)</script>",
          token: "\"unsafe",
          days: [%{day: 1, meals: ["<meal>"], energy: 200}]
        })
      )

    assert html =~ "&lt;script&gt;"
    assert html =~ "&lt;meal&gt;"
    assert html =~ "&quot;unsafe"
    assert html =~ ~s(value="pause")
    assert html =~ ~s(value="progress")
    refute html =~ ~s(value="refund")
  end

  test "a retained edition without a current publication offers ordinary use only" do
    for credit <- [nil, %{id: "fictional-credit"}] do
      html = FP005Lab.Screens.render(view(%{status: :active, published: false, credit: credit}))
      assert html =~ ~s(value="progress")
      assert html =~ ~s(value="pause")
      refute html =~ ~s(value="reassess")
      refute html =~ ~s(value="regenerate")
    end
  end

  test "editor exposes synthetic bilingual draft and publication actions" do
    html = FP005Lab.Screens.render(view(%{role: :editor, published: true, revision: 2}))

    assert html =~ ~s(value="save")
    draft = %{en: "Sample", af: "Voorbeeld"}
    reviewer = FP005Lab.Screens.render(view(%{role: :reviewer, draft: draft}))
    publisher = FP005Lab.Screens.render(view(%{role: :publisher, draft: draft, published: true}))

    for action <- ["approve_en", "approve_af"] do
      assert reviewer =~ ~s(value="#{action}")
      refute publisher =~ ~s(value="#{action}")
      refute html =~ ~s(value="#{action}")
    end

    for action <- ["publish", "withdraw"] do
      assert publisher =~ ~s(value="#{action}")
      refute reviewer =~ ~s(value="#{action}")
      refute html =~ ~s(value="#{action}")
    end

    assert html =~ ~s(name="en")
    assert html =~ ~s(name="af")
    assert html =~ "Revision: 2"
    refute html =~ ~s(value="switch_unit")
  end
end
