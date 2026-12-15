defmodule NewYou.Content.PublicHomeCopy do
  @moduledoc """
  Content-owned reader for the WELL-335 approved public homepage and shell copy.

  This bounded development reader returns exact EN/AF strings, including governed
  placeholders. It grants no production publication or participant release.
  Callers must apply the packet's placement and availability guards.
  """

  @development_build Mix.env() in [:dev, :test]
  @directory Path.expand("../../../docs/delivery/content-evidence/copy/evidence", __DIR__)
  @packets [
    {"FP001_PUBLIC_HOMEPAGE_FIRST_VISIT_BROWSER_COPY_APPROVED_v0.1.1.json",
     "3fd0e58196e7895973725f3b7fae4494e16e1004144ae5468befa98d14ffc0b4"},
    {"FP001_PUBLIC_SHELL_HEADER_FOOTER_BROWSER_COPY_APPROVED_v0.1.1.json",
     "32dc444c5dcf2a6838b02ac62294453f853abc327262a42170b45256d718f6b4"},
    {"SHARED_UI_NAVIGATION_LANGUAGE_ACCESSIBILITY_BROWSER_COPY_APPROVED_v0.1.0.json",
     "bfe81c50912a323f6ca1456b60d5cb76fff6969e6bccec592dc99cb320ce2f41"}
  ]
  @home_excluded ~w(public.home.faq.care.question public.home.availability.section.title public.home.availability.section.body)
  @shell_footer ~w(tagline account.title legal.title terms.link privacy.link legal.language_notice back_to_top.action legal.unavailable)
  @shared ~w(shared.navigation.home shared.navigation.create_account shared.navigation.login shared.language.afrikaans shared.language.english shared.language.change shared.language.required_unavailable shared.accessibility.skip shared.accessibility.open_menu shared.accessibility.close_menu)
  @class_a ~w(public.home.getting_started.account.body public.home.account_access.notice public.home.faq.browse.answer public.shell.footer.legal.language_notice public.shell.footer.legal.unavailable)
  @variables %{
    "public.shell.header.brand.home.aria_label" => "platform_name",
    "public.shell.header.language.current.announcement" => "language_name",
    "public.shell.footer.legal.unavailable" => "document_name"
  }

  items =
    Enum.map(@packets, fn {name, digest} ->
      path = Path.join(@directory, name)
      @external_resource path
      bytes = File.read!(path)

      unless Base.encode16(:crypto.hash(:sha256, bytes), case: :lower) == digest do
        raise "WELL-335 copy packet differs from its approved bytes"
      end

      bytes |> Jason.decode!() |> Map.fetch!("copy_items")
    end)

  [home, shell, shared] = items

  selected =
    Enum.filter(home, &(&1["key"] not in @home_excluded)) ++
      Enum.filter(shell, fn item ->
        String.starts_with?(item["key"], "public.shell.header.") or
          item["key"] in Enum.map(@shell_footer, &("public.shell.footer." <> &1))
      end) ++ Enum.filter(shared, &(&1["key"] in @shared))

  unless length(selected) == 65 and length(Enum.uniq_by(selected, & &1["key"])) == 65 do
    raise "WELL-335 copy selection is incomplete or duplicated"
  end

  for item <- selected, locale <- ~w(en af) do
    key = Map.fetch!(item, "key")
    text = get_in(item, [locale, "text"])
    expected_class = if key in @class_a, do: "A", else: "B"
    variables = Regex.scan(~r/\{\{([^}]+)\}\}/, text, capture: :all_but_first) |> List.flatten()
    expected_variables = if @variables[key], do: [@variables[key]], else: []

    unless item["class"] == expected_class and variables == expected_variables and
             Base.encode16(:crypto.hash(:sha256, text), case: :lower) == item[locale]["sha256"] do
      raise "WELL-335 copy class, variable, or locale digest is invalid"
    end
  end

  @copies Map.new(~w(en af), fn locale ->
            {locale, Map.new(selected, fn item -> {item["key"], item[locale]["text"]} end)}
          end)

  @doc """
  Returns the exact selected strings for an explicit locale, or `:error` when
  the locale or the bounded development copy is unavailable. No fallback or
  placeholder interpolation is performed.
  """
  @spec fetch(term()) :: {:ok, %{String.t() => String.t()}} | :error
  def fetch(locale) when locale in ["en", "af"] do
    if :erlang.andalso(@development_build, Enum.all?(@packets, &current_packet?/1)) do
      {:ok, Map.fetch!(@copies, locale)}
    else
      :error
    end
  end

  def fetch(_), do: :error

  # The file names are fixed above and never selected by a request.
  # sobelow_skip ["Traversal.FileModule"]
  defp current_packet?({name, digest}) do
    case File.read(Path.join(@directory, name)) do
      {:ok, bytes} -> Base.encode16(:crypto.hash(:sha256, bytes), case: :lower) == digest
      _ -> false
    end
  end
end
