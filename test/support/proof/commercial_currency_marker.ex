defmodule NewYou.Proof.CommercialCurrencyMarker do
  @moduledoc false

  # TEST assertion for the short currency marker only. Preserve the raw oracle
  # outside exact opaque transport values; parsed HTML alone can discard raw
  # comments, attributes and malformed markup.
  @marker "ZAR"
  @forms ["case-refresh", "case-language"]
  @actions ["/dev/operator/commercial-case/en", "/dev/operator/commercial-case/af"]
  # Pinned root layout, Phoenix.Component.form and Commercial case template
  # spellings, including config/config.exs root_tag_attribute: "phx-r".
  # The form and its two direct slot roots carry that exact Boolean; the
  # component-generated CSRF input does not. Unknown context fails closed.
  @meta ~r/(<meta[ \t\r\n]+name="csrf-token"[ \t\r\n]+content=")([^"<>]*)("[ \t\r\n]*\/?>)/
  @form ~r/(<form[ \t\r\n]+phx-r[ \t\r\n]+action="(\/dev\/operator\/commercial-case\/(?:en|af))"[ \t\r\n]+method="post"[ \t\r\n]+id="(case-refresh|case-language)"[ \t\r\n]*>)(.*?)(<\/form[ \t\r\n]*>)/s
  @csrf ~r/(<input[ \t\r\n]+name="_csrf_token"[ \t\r\n]+type="hidden"[ \t\r\n]+hidden[ \t\r\n]+value=")([^"<>]*)("[ \t\r\n]*\/?>)/
  @state ~r/(<input[ \t\r\n]+phx-r[ \t\r\n]+type="hidden"[ \t\r\n]+name="state"[ \t\r\n]+value=")([^"<>]*)("[ \t\r\n]*\/?>)/
  @intent ~r/<input[ \t\r\n]+phx-r[ \t\r\n]+type="hidden"[ \t\r\n]+name="intent"[ \t\r\n]+value="refresh"[ \t\r\n]*\/?>/

  @spec present?(binary()) :: boolean()
  def present?(html) when is_binary(html) do
    remaining = redact_verified_opaque_fields(html)
    document = LazyHTML.from_document(remaining)

    String.contains?(remaining, @marker) or
      String.contains?(LazyHTML.text(document), @marker) or
      document
      |> LazyHTML.query("*")
      |> LazyHTML.attributes()
      |> Enum.any?(fn attrs ->
        Enum.any?(attrs, fn {name, value} ->
          String.contains?(name, @marker) or String.contains?(value, @marker)
        end)
      end)
  rescue
    _ -> true
  end

  @spec assert_hidden!(binary()) :: :ok
  def assert_hidden!(html) do
    if present?(html) do
      ExUnit.Assertions.flunk("protected currency marker outside verified opaque fields")
    end

    :ok
  end

  defp redact_verified_opaque_fields(html) do
    document = LazyHTML.from_document(html)

    with {:ok, meta, forms} <- raw_inventory(html),
         {:ok, ^meta} <- parsed_meta(document),
         {:ok, parsed_forms} <- parsed_forms(document),
         true <- Enum.frequencies(forms) == Enum.frequencies(parsed_forms) do
      # Only remove the verified values, never whole tags, unknown attributes,
      # other occurrences of identical bytes or any surrounding raw content.
      body = redact_values(@meta, html)

      Regex.replace(@form, body, fn _match, opening, _action, _id, content, closing ->
        opening <> redact_values(@state, redact_values(@csrf, content)) <> closing
      end)
    else
      _ -> html
    end
  end

  defp raw_inventory(html) do
    meta =
      for [_prefix, value, _suffix] <- Regex.scan(@meta, html, capture: :all_but_first),
          do: value

    forms = Regex.scan(@form, html, capture: :all_but_first)

    with true <- valid_meta?(meta),
         {:ok, records} <-
           Enum.reduce_while(forms, {:ok, []}, fn
             [_opening, action, id, body, _closing], {:ok, acc} ->
               collect_form(raw_form(action, id, body), acc)
           end) do
      {:ok, meta, records}
    else
      _ -> :error
    end
  end

  defp raw_form(action, id, body) do
    with false <- Regex.match?(~r/<form(?:[ \t\r\n]|>)/i, body),
         [[_prefix, csrf, _suffix]] <- Regex.scan(@csrf, body, capture: :all_but_first),
         [[_prefix, state, _suffix]] <- Regex.scan(@state, body, capture: :all_but_first),
         [_once] <- Regex.scan(@intent, body),
         true <- csrf_shape?(csrf) and state_shape?(state) do
      {:ok, {id, action, csrf, state}}
    else
      _ -> :error
    end
  end

  defp parsed_meta(document) do
    case LazyHTML.query(document, "head > meta[name=csrf-token]") |> LazyHTML.attributes() do
      [] ->
        {:ok, []}

      [attrs] ->
        with {:ok, value} <- exact_value(attrs, "content", [{"name", "csrf-token"}]),
             true <- csrf_shape?(value) do
          {:ok, [value]}
        else
          _ -> :error
        end

      _ ->
        :error
    end
  end

  defp parsed_forms(document) do
    Enum.reduce_while(@forms, {:ok, []}, fn id, {:ok, acc} ->
      collect_form(parsed_form_node(document, id), acc)
    end)
  end

  defp parsed_form_node(document, id) do
    selector = "form##{id}"
    nodes = LazyHTML.query(document, "##{id}")

    case {LazyHTML.tag(nodes), LazyHTML.attributes(nodes)} do
      {[], []} -> :absent
      {["form"], [attrs]} -> parsed_form(document, selector, id, attrs)
      _ -> :error
    end
  end

  defp collect_form({:ok, record}, acc), do: {:cont, {:ok, [record | acc]}}
  defp collect_form(:absent, acc), do: {:cont, {:ok, acc}}
  defp collect_form(:error, _acc), do: {:halt, :error}

  defp parsed_form(document, selector, id, attrs) do
    with {:ok, action} <-
           exact_value(attrs, "action", [{"id", id}, {"method", "post"}, {"phx-r", ""}]),
         true <- action in @actions,
         {:ok, "refresh"} <-
           child_value(document, selector, "intent", [{"type", "hidden"}, {"phx-r", ""}]),
         {:ok, csrf} <-
           child_value(document, selector, "_csrf_token", [{"type", "hidden"}, {"hidden", ""}]),
         {:ok, state} <-
           child_value(document, selector, "state", [{"type", "hidden"}, {"phx-r", ""}]),
         true <- csrf_shape?(csrf) and state_shape?(state) do
      {:ok, {id, action, csrf, state}}
    else
      _ -> :error
    end
  end

  defp child_value(document, selector, name, fixed) do
    case LazyHTML.query(document, "#{selector} > input[name=#{name}]") |> LazyHTML.attributes() do
      [attrs] -> exact_value(attrs, "value", [{"name", name} | fixed])
      _ -> :error
    end
  end

  defp exact_value(attrs, name, fixed) do
    case Enum.split_with(attrs, fn {attr, _value} -> attr == name end) do
      {[{^name, value}], other} ->
        if Enum.sort(other) == Enum.sort(fixed), do: {:ok, value}, else: :error

      _ ->
        :error
    end
  end

  defp redact_values(pattern, html),
    do: Regex.replace(pattern, html, fn _match, prefix, _value, suffix -> prefix <> suffix end)

  defp valid_meta?([]), do: true
  defp valid_meta?([one]), do: csrf_shape?(one)
  defp valid_meta?(_), do: false

  # Shape checks bind the pinned renderer's opaque transport format only.
  # They do not verify a credential or authorize any use of one.
  defp csrf_shape?(value), do: Regex.match?(~r/\A[A-Za-z0-9_-]{56}\z/, value)

  defp state_shape?("XCP." <> encoded) do
    case Base.url_decode64(encoded, padding: false) do
      {:ok, bytes} when byte_size(bytes) > 40 ->
        Base.url_encode64(bytes, padding: false) == encoded

      _ ->
        false
    end
  end

  defp state_shape?(_), do: false
end
