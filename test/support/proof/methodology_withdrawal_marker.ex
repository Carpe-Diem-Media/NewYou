defmodule NewYou.Proof.MethodologyWithdrawalMarker do
  @moduledoc false
  import ExUnit.Assertions, only: [assert: 1]

  # The withdrawn one-candidate TEST page has precisely these three forms.
  # Compare the complete raw and parsed inventories before removing only the
  # two encrypted intent value byte ranges. No CSRF or recovery value is exempt.
  @marker "One"
  @ids ~w(language refresh recover)
  @path "/operations/methodology/"
  @form ~r/(<form[ \t\r\n]+phx-r[ \t\r\n]+action="(\/operations\/methodology\/(?:en|af))"[ \t\r\n]+method="post"[ \t\r\n]+(?:id="(language|refresh)"[ \t\r\n]+data-methodology|hidden[ \t\r\n]+id="(recover)")[ \t\r\n]*>)(.*?)(<\/form[ \t\r\n]*>)/s
  @csrf ~r/<input[ \t\r\n]+name="_csrf_token"[ \t\r\n]+type="hidden"[ \t\r\n]+hidden[ \t\r\n]+value="([^"<>]*)"[ \t\r\n]*\/?>/
  @intent ~r/(<input[ \t\r\n]+phx-r[ \t\r\n]+type="hidden"[ \t\r\n]+name="intent"[ \t\r\n]+value=")([^"<>]*)("[ \t\r\n]*\/?>)/
  @empty_intent ~r/<input[ \t\r\n]+phx-r[ \t\r\n]+type="hidden"[ \t\r\n]+name="intent"[ \t\r\n]*\/?>/
  @button ~r/<button[ \t\r\n]+phx-r[ \t\r\n]+type="submit"[ \t\r\n]+class="([^"<>]+)"[ \t\r\n]+data-variant="secondary"[ \t\r\n]+data-treatment="flat"[ \t\r\n]*>([^<]*)<\/button[ \t\r\n]*>/
  @active_body Regex.compile!(
                 "\\A\\s*" <>
                   Regex.source(@csrf) <>
                   "\\s*" <> Regex.source(@intent) <> "\\s*" <> Regex.source(@button) <> "\\s*\\z"
               )
  @recover_body Regex.compile!(
                  "\\A\\s*" <>
                    Regex.source(@csrf) <>
                    "\\s*" <>
                    Regex.source(@empty_intent) <> "\\s*" <> Regex.source(@button) <> "\\s*\\z"
                )

  @spec assert_hidden!(binary(), list()) :: :ok
  def assert_hidden!(html, events) do
    case location(html) do
      :absent ->
        :ok

      where ->
        admission = if events == [], do: :absent, else: :present
        ExUnit.Assertions.flunk("withdrawal marker in #{where}, admission #{admission}")
    end

    assert events == []
    :ok
  end

  @spec location(binary()) ::
          :absent | :preview_text | :body_text | :csrf_value | :intent_value | :other_markup
  def location(html) when is_binary(html) do
    html |> redact_verified_intents() |> classify()
  rescue
    _ -> :other_markup
  end

  @doc false
  @spec raw_location(binary()) :: atom()
  def raw_location(html) when is_binary(html), do: classify(html)

  defp classify(html) do
    doc = LazyHTML.from_document(html)

    cond do
      text_marker?(doc, "#preview") ->
        :preview_text

      text_marker?(doc, "body") ->
        :body_text

      input_marker?(doc, "_csrf_token") ->
        :csrf_value

      input_marker?(doc, "intent") ->
        :intent_value

      String.contains?(html, @marker) or text_marker?(doc, "html") or attribute_marker?(doc) ->
        :other_markup

      true ->
        :absent
    end
  end

  defp text_marker?(doc, selector),
    do: doc |> LazyHTML.query(selector) |> LazyHTML.text() |> String.contains?(@marker)

  defp input_marker?(doc, name) do
    doc
    |> LazyHTML.query("input[name=#{name}]")
    |> LazyHTML.attribute("value")
    |> Enum.any?(&String.contains?(&1, @marker))
  end

  defp attribute_marker?(doc) do
    doc
    |> LazyHTML.query("*")
    |> LazyHTML.attributes()
    |> Enum.any?(fn attrs ->
      Enum.any?(attrs, fn {name, value} ->
        String.contains?(name, @marker) or String.contains?(value, @marker)
      end)
    end)
  end

  @doc false
  @spec inert_copy!(binary()) :: binary()
  def inert_copy!(html) when is_binary(html) do
    if verified_inventory?(html) do
      # Fixed inert XCP-shaped bytes, never authenticated or submitted. This
      # witness is used only in the real fixture's in-memory response copy.
      replace_intents(html, "XCP.One" <> String.duplicate("A", 57))
    else
      ExUnit.Assertions.flunk("withdrawn response does not match the exact intent inventory")
    end
  end

  defp redact_verified_intents(html) do
    if verified_inventory?(html), do: replace_intents(html, ""), else: html
  end

  defp verified_inventory?(html) do
    doc = LazyHTML.from_document(html)

    with {:ok, raw} <- raw_inventory(html),
         {:ok, parsed} <- parsed_inventory(doc) do
      raw == parsed and withdrawn_page?(doc, raw)
    else
      _ -> false
    end
  end

  defp replace_intents(html, replacement) do
    Regex.replace(@form, html, fn _match, opening, _action, active, _recover, body, closing ->
      replace_form(opening, active, body, closing, replacement)
    end)
  end

  defp replace_form(opening, active, body, closing, replacement) do
    remaining = if active == "", do: body, else: replace_intent(body, replacement)
    opening <> remaining <> closing
  end

  defp replace_intent(body, replacement) do
    Regex.replace(@intent, body, fn _match, prefix, _value, suffix ->
      prefix <> replacement <> suffix
    end)
  end

  defp raw_inventory(html) do
    forms = Regex.scan(@form, html, capture: :all_but_first)

    # The raw parser must account for every form opening and closing, including
    # nested, unknown or comment lookalikes; DOM repair cannot hide these.
    if length(forms) == 3 and length(Regex.scan(~r/<form(?:[ \t\r\n]|>)/i, html)) == 3 and
         length(Regex.scan(~r/<\/form[ \t\r\n]*>/i, html)) == 3 do
      rows = Enum.map(forms, &raw_form/1)
      inventory(rows)
    else
      :error
    end
  end

  defp raw_form([_opening, action, active, "", body, _closing]) do
    case Regex.run(@active_body, body, capture: :all_but_first) do
      [csrf, _prefix, intent, _suffix, class, label] ->
        row(active, action, csrf, intent, class, label)

      _ ->
        :error
    end
  end

  defp raw_form([_opening, action, "", "recover", body, _closing]) do
    case Regex.run(@recover_body, body, capture: :all_but_first) do
      [csrf, class, label] -> row("recover", action, csrf, nil, class, label)
      _ -> :error
    end
  end

  defp raw_form(_), do: :error

  defp inventory(rows) do
    if Enum.all?(rows, &is_map/1) and Enum.sort(Enum.map(rows, & &1.id)) == Enum.sort(@ids),
      do: {:ok, Enum.sort_by(rows, & &1.id)},
      else: :error
  end

  defp parsed_inventory(doc) do
    case LazyHTML.query(doc, "form") |> LazyHTML.tag() do
      ["form", "form", "form"] -> inventory(Enum.map(@ids, &parsed_form(doc, &1)))
      _ -> :error
    end
  end

  defp parsed_form(doc, id) do
    selector = if id == "recover", do: "main > form##{id}", else: "main > nav > form##{id}"
    nodes = LazyHTML.query(doc, "##{id}")
    fixed = if id == "recover", do: [{"hidden", ""}], else: [{"data-methodology", ""}]
    attrs = [{"id", id}, {"method", "post"}, {"phx-r", ""} | fixed]

    with {["form"], [form_attrs]} <- {LazyHTML.tag(nodes), LazyHTML.attributes(nodes)},
         ["form"] <- LazyHTML.query(doc, selector) |> LazyHTML.tag(),
         {:ok, action} <- exact_value(form_attrs, "action", attrs),
         {:ok, csrf, intent, class, label} <- parsed_children(doc, selector, id) do
      row(id, action, csrf, intent, class, label)
    else
      _ -> :error
    end
  end

  defp parsed_children(doc, selector, id) do
    nodes = LazyHTML.query(doc, "#{selector} > *")

    with {["input", "input", "button"], [csrf_attrs, intent_attrs, button_attrs]} <-
           {LazyHTML.tag(nodes), LazyHTML.attributes(nodes)},
         {:ok, csrf} <-
           exact_value(csrf_attrs, "value", [
             {"name", "_csrf_token"},
             {"type", "hidden"},
             {"hidden", ""}
           ]),
         {:ok, intent} <- parsed_intent(id, intent_attrs),
         {:ok, class} <-
           exact_value(button_attrs, "class", [
             {"phx-r", ""},
             {"type", "submit"},
             {"data-variant", "secondary"},
             {"data-treatment", "flat"}
           ]),
         [] <- LazyHTML.query(doc, "#{selector} > button > *") |> LazyHTML.tag() do
      {:ok, csrf, intent, class, LazyHTML.query(doc, "#{selector} > button") |> LazyHTML.text()}
    else
      _ -> :error
    end
  end

  defp parsed_intent("recover", attrs) do
    if Enum.sort(attrs) == Enum.sort(intent_attrs()), do: {:ok, nil}, else: :error
  end

  defp parsed_intent(_, attrs), do: exact_value(attrs, "value", intent_attrs())
  defp intent_attrs, do: [{"phx-r", ""}, {"type", "hidden"}, {"name", "intent"}]

  defp exact_value(attrs, name, fixed) do
    case Enum.split_with(attrs, fn {attr, _} -> attr == name end) do
      {[{^name, value}], rest} ->
        if Enum.sort(rest) == Enum.sort(fixed), do: {:ok, value}, else: :error

      _ ->
        :error
    end
  end

  defp row(id, action, csrf, intent, class, label) do
    if Regex.match?(~r/\A[A-Za-z0-9_-]{56}\z/, csrf) and intent_shape?(id, intent) do
      %{
        id: id,
        action: action,
        csrf: csrf,
        intent: intent,
        class: class,
        label: String.trim(label)
      }
    else
      :error
    end
  end

  defp intent_shape?("recover", nil), do: true

  defp intent_shape?(id, "XCP." <> encoded)
       when id in ["language", "refresh"] and byte_size(encoded) <= 2044 do
    case Base.url_decode64(encoded, padding: false) do
      {:ok, bytes} when byte_size(bytes) > 40 ->
        Base.url_encode64(bytes, padding: false) == encoded

      _ ->
        false
    end
  end

  defp intent_shape?(_, _), do: false

  # These labels are the pinned approved methodology copy. A changed locale,
  # state, control or form context is not eligible for the TEST-only exception.
  defp withdrawn_page?(doc, rows) do
    by_id = Map.new(rows, &{&1.id, &1})
    refresh = by_id["refresh"]
    locale = String.replace_prefix(refresh.action, @path, "")

    case withdrawn_copy(locale) do
      {:ok, status, label, other, language} ->
        withdrawn_state?(doc, status) and
          refresh.label == label and by_id["recover"].label == label and
          by_id["recover"].action == refresh.action and
          by_id["language"].action == @path <> other and by_id["language"].label == language

      _ ->
        false
    end
  end

  defp withdrawn_state?(doc, status) do
    state = LazyHTML.query(doc, "main section div[role=status] > strong")

    LazyHTML.tag(state) == ["strong"] and String.trim(LazyHTML.text(state)) == status and
      LazyHTML.tag(LazyHTML.query(doc, "#preview, #review-input, #preview-action")) == []
  end

  defp withdrawn_copy("en"), do: {:ok, "Withdrawn", "Refresh status", "af", "Afrikaans"}
  defp withdrawn_copy("af"), do: {:ok, "Teruggetrek", "Verfris status", "en", "Engels"}
  defp withdrawn_copy(_), do: :error
end
