defmodule NewYou.Content.PublicHomeCopyTest do
  use ExUnit.Case, async: true

  alias NewYou.Content.PublicHomeCopy

  @home_excluded ~w(public.home.faq.care.question public.home.availability.section.title public.home.availability.section.body)
  @shell_footer ~w(tagline account.title legal.title terms.link privacy.link legal.language_notice back_to_top.action legal.unavailable)
  @shared ~w(shared.navigation.home shared.navigation.create_account shared.navigation.login shared.language.afrikaans shared.language.english shared.language.change shared.language.required_unavailable shared.accessibility.skip shared.accessibility.open_menu shared.accessibility.close_menu)
  @directory Path.expand("../../../docs/delivery/content-evidence/copy/evidence", __DIR__)

  test "returns exactly the selected approved bytes in each locale" do
    home = packet("FP001_PUBLIC_HOMEPAGE_FIRST_VISIT_BROWSER_COPY_APPROVED_v0.1.1.json")
    shell = packet("FP001_PUBLIC_SHELL_HEADER_FOOTER_BROWSER_COPY_APPROVED_v0.1.1.json")

    shared =
      packet("SHARED_UI_NAVIGATION_LANGUAGE_ACCESSIBILITY_BROWSER_COPY_APPROVED_v0.1.0.json")

    selected =
      Enum.filter(home, &(&1["key"] not in @home_excluded)) ++
        Enum.filter(shell, fn item ->
          String.starts_with?(item["key"], "public.shell.header.") or
            item["key"] in Enum.map(@shell_footer, &("public.shell.footer." <> &1))
        end) ++ Enum.filter(shared, &(&1["key"] in @shared))

    assert length(selected) == 65

    for locale <- ~w(en af) do
      expected = Map.new(selected, fn item -> {item["key"], item[locale]["text"]} end)
      assert {:ok, ^expected} = PublicHomeCopy.fetch(locale)
      assert map_size(expected) == 65

      for item <- selected do
        assert Base.encode16(:crypto.hash(:sha256, item[locale]["text"]), case: :lower) ==
                 item[locale]["sha256"]
      end
    end
  end

  test "rejects unsupported locale values without fallback" do
    for locale <- ["", "EN", "fr", :en, nil], do: assert(:error = PublicHomeCopy.fetch(locale))
  end

  defp packet(filename) do
    @directory
    |> Path.join(filename)
    |> File.read!()
    |> Jason.decode!()
    |> Map.fetch!("copy_items")
  end
end
