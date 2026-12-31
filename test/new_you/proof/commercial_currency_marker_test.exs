defmodule NewYou.Proof.CommercialCurrencyMarkerTest do
  use ExUnit.Case, async: true

  alias NewYou.Proof.CommercialCurrencyMarker, as: Marker

  # Inert deterministic field data; not real credentials or an authenticated
  # encrypted message. The positive control models pinned markup only.
  @csrf "ZAR" <> String.duplicate("A", 53)
  @state "XCP.ZAR" <> String.duplicate("A", 57)
  @meta ~s(<meta name="csrf-token" content="#{@csrf}">)
  @input_csrf ~s(<input name="_csrf_token" type="hidden" hidden value="#{@csrf}">)
  @input_state ~s(<input type="hidden" name="state" value="#{@state}">)
  @intent ~s(<input type="hidden" name="intent" value="refresh">)
  @fields @input_csrf <> @intent <> @input_state

  test "old raw currency assertion fails on a deterministic opaque token match" do
    html = doc(@meta, form("case-refresh", @fields) <> form("case-language", @fields, "af"))

    assert html =~ "ZAR"

    assert_raise ExUnit.AssertionError, fn ->
      refute html =~ "ZAR"
    end

    refute Marker.present?(html)
    assert :ok = Marker.assert_hidden!(html)
  end

  test "verified fields do not hide genuine text or structural attributes" do
    for visible <- [
          "<p>ZAR 123.00</p>",
          ~s(<section id="case-propose-ZAR">restricted</section>),
          ~s(<p title="ZAR">status</p>),
          "<!-- ZAR -->",
          "<p>ZA<span>R</span></p>",
          "<p>&#90;AR</p>",
          ~s(<p title="&#90;AR">status</p>)
        ] do
      assert Marker.present?(doc(@meta, form("case-refresh", @fields) <> visible))
    end
  end

  test "unknown or malformed fields and extra and duplicate attributes remain raw" do
    for unknown <- [
          form("other", @fields),
          ~s(<input type="hidden" name="other" value="#{@state}">),
          form(
            "case-refresh",
            @input_csrf <> @intent <> ~s(<input type="hidden" name="state" value="ZAR">)
          ),
          form(
            "case-refresh",
            @input_csrf <>
              @intent <> ~s(<input type="hidden" name="state" value="#{@state}" title="other">)
          ),
          form(
            "case-refresh",
            @input_csrf <>
              @intent <> ~s(<input type="hidden" name="state" value="#{@state}" value="other">)
          ),
          form("case-refresh", @fields <> @input_state),
          form("case-refresh", @fields) <> form("case-refresh", ""),
          "<!-- " <> @input_state <> " -->",
          ~s(<p title='#{@input_state}'>status</p>)
        ] do
      assert Marker.present?(doc("", unknown))
    end
  end

  test "unverified form context, intent, duplicates and nesting are not exempt" do
    correct = form("case-refresh", @fields)

    for wrong_context <- [
          String.replace(correct, ~s(method="post"), ~s(method="get")),
          String.replace(
            correct,
            ~s(action="/dev/operator/commercial-case/en"),
            ~s(action="/other")
          ),
          String.replace(correct, ~s(id="case-refresh"), ~s(id="case-refresh" id="extra")),
          String.replace(correct, ~s(id="case-refresh"), ~s(id="case-refresh" title="other")),
          String.replace(correct, @intent, ""),
          String.replace(
            correct,
            @intent,
            ~s(<input type="hidden" name="intent" value="propose">)
          ),
          String.replace(correct, @intent, @intent <> @intent),
          String.replace(correct, @intent, "<div>" <> @intent <> "</div>"),
          String.replace(correct, @input_state, "<div>" <> @input_state <> "</div>"),
          "<!-- " <> correct <> " -->",
          correct <> ~s(<div id="case-refresh">other context</div>),
          form("case-refresh", form("case-language", @fields, "af"))
        ] do
      assert Marker.present?(doc(@meta, wrong_context))
    end
  end

  test "the same opaque bytes in other raw locations still fail; other markers remain" do
    html = doc(@meta, form("case-language", @fields, "af") <> "<p>#{@state}</p>")
    assert Marker.present?(html)

    html = doc(@meta, form("case-refresh", @fields) <> "<!-- #{@input_state} -->")
    assert Marker.present?(html)

    html =
      doc(@meta, form("case-refresh", @fields) <> ~s(<form id="case-propose">accepted</form>))

    refute Marker.present?(html)
    assert html =~ "case-propose"
  end

  test "assertion failure contains only a fixed sanitized category" do
    failure =
      assert_raise ExUnit.AssertionError, fn ->
        Marker.assert_hidden!(doc("", "<p>ZAR sensitive synthetic canary</p>"))
      end

    assert String.trim(Exception.message(failure)) ==
             "protected currency marker outside verified opaque fields"

    refute Exception.message(failure) =~ "sensitive synthetic canary"
  end

  defp doc(meta, body), do: "<!doctype html><html><head>#{meta}</head><body>#{body}</body></html>"

  defp form(id, inputs, locale \\ "en"),
    do:
      ~s(<form action="/dev/operator/commercial-case/#{locale}" method="post" id="#{id}">#{inputs}</form>)
end
