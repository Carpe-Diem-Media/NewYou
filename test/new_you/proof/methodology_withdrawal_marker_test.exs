defmodule NewYou.Proof.MethodologyWithdrawalMarkerTest do
  use ExUnit.Case, async: true
  alias NewYou.Proof.MethodologyWithdrawalMarker, as: Marker

  @approval "docs/delivery/content-evidence/copy/evidence/FP003_METHODOLOGY_OPERATOR_COPY_APPROVED_v0.1.0.json"
  @external_resource @approval
  @items File.read!(@approval) |> Jason.decode!() |> Map.fetch!("copy_items")
  # Inert serialized shape only. Never submitted, persisted, decrypted or used
  # to authorize a request. No actual credential bytes are retained in tests.
  @inert_token "XCP.One" <> String.duplicate("A", 57)
  @quiet "XCP.Sil" <> String.duplicate("A", 57)

  test "raw withdrawal oracle fails on pinned rendered inert intent copy in both locales" do
    for locale <- ["en", "af"] do
      html = rendered(locale)
      assert html =~ "One"
      assert Marker.raw_location(html) == :intent_value
      assert_raise ExUnit.AssertionError, fn -> refute html =~ "One" end
      assert Marker.location(html) == :absent
      assert :ok = Marker.assert_hidden!(html, [])
      quiet = String.replace(html, @inert_token, @quiet)
      copy = Marker.inert_copy!(quiet)
      assert copy == html
      assert Marker.raw_location(copy) == :intent_value
      assert Marker.location(copy) == :absent

      assert_raise ExUnit.AssertionError, fn ->
        Marker.assert_hidden!(html, [:synthetic_admission])
      end
    end
  end

  test "visible, structural, raw, unknown and mixed markers are not ignored" do
    for inserted <- [
          ~s(<div id="preview">One</div>),
          "<p>One</p>",
          "<p>O<span>ne</span></p>",
          "<p>&#79;ne</p>",
          ~s(<p title="&#79;ne">Status</p>),
          ~s(<p id="restricted-One">Status</p>),
          "<!-- One -->",
          ~s(<input type="hidden" name="unknown" value="#{@inert_token}">),
          "<!-- " <> @inert_token <> " -->"
        ] do
      html = String.replace(rendered("en"), "</main>", inserted <> "</main>", global: false)
      refute Marker.location(html) == :absent
    end

    mixed =
      String.replace(
        rendered("en"),
        String.duplicate("A", 56),
        "One" <> String.duplicate("A", 53),
        global: false
      )

    assert Marker.location(mixed) == :csrf_value

    assert Marker.location(~s(<input name="_csrf_token" value="synthetic-One">)) == :csrf_value
    assert Marker.location(~s(<input name="intent" value="#{@inert_token}">)) == :intent_value
  end

  test "malformed, duplicate, extra, nested and wrong-form contexts remain raw" do
    html = rendered("en")
    input = ~s(<input phx-r type="hidden" name="intent" value="#{@inert_token}">)

    for {original, replacement} <- [
          {~s(id="language" data-methodology), ~s(id="other" data-methodology)},
          {~s(id="language" data-methodology), ~s(id="language" id="other" data-methodology)},
          {~s(id="language" data-methodology),
           ~s(id="language" data-methodology data-recovery="#{@inert_token}")},
          {~s(id="language" data-methodology), ~s(id="language" data-methodology="wrong")},
          {~s(method="post"), ~s(method="get")},
          {~s(action="/operations/methodology/af"), ~s(action="/operations/methodology/en")},
          {input, String.replace(input, "phx-r ", "")},
          {input, String.replace(input, "phx-r ", "phx-r phx-r ")},
          {input,
           String.replace(
             input,
             ~s(value="#{@inert_token}"),
             ~s(value="#{@inert_token}" value="other")
           )},
          {input,
           String.replace(
             input,
             ~s(value="#{@inert_token}"),
             ~s(value="#{@inert_token}" title="extra")
           )},
          {input, String.replace(input, @inert_token, "One")},
          {input, String.replace(input, @inert_token, "XCP.One" <> String.duplicate("A", 2045))},
          {input, input <> input},
          {input, "<div>" <> input <> "</div>"},
          {input, "<form>" <> input <> "</form>"},
          {input, "<!-- " <> input <> " -->"},
          {input, input <> ~s(<input type="hidden" name="extra" value="safe">)},
          {~s(<input phx-r type="hidden" name="intent">),
           ~s(<input phx-r type="hidden" name="intent" value="#{@quiet}">)},
          {"</main>", ~s(<form id="extra"></form></main>)},
          {"</main>", ~s(<div id="language"></div></main>)},
          {"</main>", ~s(<div id="preview">unexpected</div></main>)},
          {"Withdrawn", "Retired"}
        ] do
      changed = String.replace(html, original, replacement, global: false)
      assert changed != html
      refute Marker.location(changed) == :absent
    end
  end

  defp rendered(locale) do
    copy =
      for %{"key" => "operator.assessment_methodology." <> key} = item <- @items,
          into: %{},
          do: {key, item[locale]["text"]}

    target = %{id: "inert-id", version: 1, digest: String.duplicate("a", 64)}

    view = %{
      target: target,
      versions: [target],
      scope: :publish,
      latest: true,
      neutral: false,
      state: :withdrawn,
      payload: nil,
      decisions: [],
      reviews: %{},
      preview: false
    }

    # Synthetic masked CSRF shape only; fixtures never send a request. Reset
    # the process-local prior value even on a rendering failure.
    absent = make_ref()
    previous = Process.get(:plug_masked_csrf_token, absent)
    Process.put(:plug_masked_csrf_token, String.duplicate("A", 56))

    try do
      NewYouWeb.MethodologyHTML.show(%{
        __changed__: nil,
        page_language: locale,
        path: "/operations/methodology/" <> locale,
        copy: copy,
        view: view,
        key: :inert,
        token: fn _, _, _, _ -> @inert_token end,
        status: nil,
        preview: true
      })
      |> Phoenix.HTML.Safe.to_iodata()
      |> IO.iodata_to_binary()
    after
      if previous == absent,
        do: Process.delete(:plug_masked_csrf_token),
        else: Process.put(:plug_masked_csrf_token, previous)
    end
  end
end
