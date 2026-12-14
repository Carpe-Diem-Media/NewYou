defmodule NewYouWeb.DeclaredProfileControllerTest do
  use ExUnit.Case, async: false

  import NewYou.Commerce.OfferFixtures
  import NewYou.Proof.DeclarationFixtures
  alias NewYou.{Identity, Temperament}
  alias NewYou.Commerce.PaidFixtureBundle
  alias NewYou.Proof.P805
  alias NewYou.Temperament.{Declaration, ProfileSelection}

  @sources "docs/delivery/content-evidence/copy/evidence/sources/FP-003-VS-01-T02_COPY_CANDIDATE_v0.1.1"
  @fields %{"origin" => "self_reported", "primary" => "blue", "secondary" => ""}

  for product <- [:plan, :bundle],
      origin <- ["self_reported", "book_derived"],
      locale <- ["en", "af"] do
    test "AC007/053/072/078/083 #{origin} × #{product} in #{locale}" do
      product = unquote(product)
      origin = unquote(origin)
      locale = unquote(locale)
      copy = File.read!(@sources <> "." <> locale <> ".json") |> Jason.decode!()
      t = fn key -> Map.fetch!(copy, "temperament.declaration." <> key) end

      with_source(product, fn party, purchase ->
        allow(party)
        before = rights(party)
        session = session(party, purchase)
        page = get(session, locale)
        assert page.status == 200
        assert Plug.Conn.get_resp_header(page, "cache-control") == ["no-store"]
        assert Plug.Conn.get_resp_header(page, "referrer-policy") == ["no-referrer"]
        assert text(page, "h1") == t.("title")

        assert text(page, "main") =~
                 t.(unquote(if(product == :plan, do: "plan_only", else: "bundle")))

        assert text(page, "main") =~ t.("difference")
        assert text(page, "main") =~ t.("later")
        assert text(page, "#current") == ""
        assert text(page, "#choose") == ""
        refute page.resp_body =~ " checked"
        assert Enum.count(controls(page, "fieldset legend")) == 3
        secondary = unquote(if origin == "book_derived", do: "green", else: "")
        fields = %{@fields | "origin" => origin, "secondary" => secondary}
        saved = post(session, locale, form(page, "save", fields))
        assert saved.status == 200
        assert text(saved, "#saved") =~ t.(origin)
        assert text(saved, "#saved") =~ t.("blue")
        assert text(saved, "#saved") =~ t.("green") == unquote(origin == "book_derived")
        assert text(saved, "#current") == ""
        assert rows(ProfileSelection, party) == []
        assert [%{id: id, purchase_id: ^purchase}] = rows(Declaration, party)
        paused = request(session, :get, "/temperament/#{locale}/pause", %{})
        assert text(paused, "main") == copy["shared.action.resume"]
        assert rows(ProfileSelection, party) == []
        resumed = get(session, locale)
        assert text(resumed, "#saved") == text(saved, "#saved")
        current = post(session, locale, form(resumed, "choose"))
        assert text(current, "#current") =~ t.(origin)
        assert text(current, "#current") =~ t.("tip")
        assert text(current, "#choose") == ""
        assert {:ok, %{id: ^id}} = Temperament.selected_profile(party.credentials, purchase)
        assert [%{declaration_id: ^id}] = rows(ProfileSelection, party)

        assert LazyHTML.attribute(controls(current, "#continue"), "action") == [
                 "/temperament/#{locale}/continue"
               ]

        next = handoff(session, locale, form(current, "continue"))
        assert text(next, "#handoff") =~ t.(origin)
        assert text(next, "#handoff") =~ t.("blue")
        assert text(next, "form") == ""
        assert rights(party) == before
      end)
    end
  end

  test "AC001/002/003/016/057/070/078 recipient session, purpose, exact source and own action only" do
    P805.with_fixture(fn ->
      PaidFixtureBundle.with_paid_bundle(fn %{recipient: party, payer: payer, accepted: accepted} ->
        purchase = accepted.purchase_id
        allow(payer)
        s = session(party, purchase)
        assert get(s).status == 404
        allow(party)
        saved = post(s, "en", form(get(s), "save", @fields))
        choice = form(saved, "choose")
        missing = get(%{s | declaration_purchase_id: uuid()})
        assert missing.status == 404
        assert Plug.Conn.get_resp_header(missing, "content-type") == ["text/plain; charset=utf-8"]

        for denied <- [
              %{
                s
                | identity_session_id: payer.credentials.session_id,
                  identity_token: payer.credentials.token
              },
              Map.drop(s, [:identity_session_id, :identity_token]),
              %{s | identity_token: "expired"},
              %{s | declaration_purchase_id: uuid()}
            ] do
          assert get(denied).resp_body == missing.resp_body
          assert post(denied, "en", choice).status == 404
        end

        assert post(s, "en", Map.put(choice, "staff", "true")).status == 404
        assert post(s, "en", Map.put(choice, "intent", "forged")).status == 404

        ExUnit.CaptureLog.capture_log(fn ->
          assert post(s, "en", Map.delete(choice, "_csrf_token")).status == 403
        end)

        assert post(s, "af", choice).status == 404
        assert :ok = Identity.revoke_session(party.credentials)
        assert get(s).status == 404
        assert post(s, "en", choice).status == 404
        assert rows(ProfileSelection, party) == []
      end)
    end)
  end

  test "AC017/053 multiple sources require explicit scope and a sibling never inherits the winner" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      original = session(party, purchase)
      unbound = Map.delete(original, :declaration_purchase_id)
      assert get(unbound).status == 200
      sibling = PaidFixtureBundle.grant_unrelated_plan!(party)
      before = rights(party)
      assert get(unbound).status == 404
      saved = post(original, "en", form(get(original), "save", @fields))
      choice = form(saved, "choose")
      other = %{original | declaration_purchase_id: sibling.purchase_id}
      assert get(other).status == 200
      assert post(other, "en", choice).status == 404
      assert handoff(original, "en", choice).status == 404
      assert rows(ProfileSelection, party) == []
      assert post(original, "en", choice).status == 200
      assert text(get(other), "#current") == ""
      assert text(get(other), "#saved") == ""
      assert rights(party) == before
    end)
  end

  test "AC070 actual recovery invalidates the prior session and cannot grant declaration purpose" do
    with_recovered_source(fn party, purchase, fresh ->
      recovered = session(%{party | credentials: fresh}, purchase)
      assert get(recovered).status == 404
      allow(party)
      assert get(session(party, purchase)).status == 404
      assert get(recovered).status == 200
      assert rows(Declaration, party) == []
    end)
  end

  test "AC017/078/083 stale replay shows actual winner, abandonment and old continuation cannot replace it" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      s = session(party, purchase)
      first = post(s, "en", form(get(s), "save", @fields))
      choose = form(first, "choose")
      current = post(s, "en", choose)
      old = form(current, "continue")
      second = post(s, "en", form(current, "save", %{@fields | "primary" => "red"}))
      assert text(get(s), "#current") =~ "Blue"
      assert text(second, "#saved") =~ "Red"
      assert post(s, "en", form(second, "choose")).status == 200
      assert text(post(s, "en", choose), "#current") =~ "Red"
      assert handoff(s, "en", old).status == 404
      assert length(rows(ProfileSelection, party)) == 2
      assert text(get(s), "#current") =~ "Red"
    end)
  end

  test "AC043/067 bounded validation, no protected echoes, storage, URL, diagnostic or telemetry leaks" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      s = session(party, purchase)
      page = get(s)
      token = form(page, "save", @fields)
      marker = "sensitive-" <> uuid()
      needles = [marker, purchase, s.identity_token, party.account_id, token["intent"]]
      handler = make_ref()

      events = [
        [:new_you, :repo, :query],
        [:phoenix, :endpoint, :start],
        [:phoenix, :endpoint, :stop],
        [:phoenix, :router_dispatch, :start]
      ]

      :ok = :telemetry.attach_many(handler, events, &__MODULE__.observe/4, {self(), needles})

      try do
        log =
          ExUnit.CaptureLog.capture_log(fn ->
            for extra <- [
                  %{"raw" => marker},
                  %{"origin" => "digitally_assessed"},
                  %{"primary" => marker},
                  %{"primary" => ["red"]},
                  %{"intent" => String.duplicate("a", 1025)}
                ] do
              denied = post(s, "en", Map.merge(token, extra))
              assert denied.status in [404, 422]
              refute denied.resp_body =~ marker
            end

            invalid = post(s, "en", Map.put(token, "secondary", "blue"))
            assert invalid.status == 422
            assert text(invalid, "[role=alert]") =~ "different secondary"
            ok = post(s, "en", token)
            assert ok.status == 200
            assert :binary.match(ok.resp_body, needles) == :nomatch
            assert text(ok, "#saved") =~ "Blue"
            assert Plug.Conn.get_resp_header(ok, "location") == []
          end)

        assert :binary.match(log, needles) == :nomatch
        assert_received :observed_request
        refute_received {:leak, _}
        NewYou.Repo.query!("SELECT $1::text", [marker], log: false)
        assert_received {:leak, [:new_you, :repo, :query]}
        assert [_] = rows(Declaration, party)
      after
        :telemetry.detach(handler)
      end
    end)
  end

  def observe(event, _, metadata, {owner, needles}) do
    if self() == owner do
      if event == [:phoenix, :endpoint, :stop], do: send(owner, :observed_request)

      if :binary.match(:erlang.term_to_binary(metadata), needles) != :nomatch,
        do: send(owner, {:leak, event})
    end
  end

  test "AC067/072 B-D lost save and choice responses recover once on fresh connections" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      s = session(party, purchase)
      before = rights(party)
      save = form(get(s), "save", @fields)
      discard_response(s, save)
      assert [%{id: id}] = rows(Declaration, party)
      assert rows(ProfileSelection, party) == []
      recovered = fresh(fn -> get(s) end)
      assert text(recovered, "#saved") =~ "Blue"
      assert fresh(fn -> post(s, "en", save) end).status == 200
      refute post(s, "en", Map.put(save, "primary", "red")).status == 200
      assert [%{id: ^id}] = rows(Declaration, party)
      choose = form(recovered, "choose")
      discard_response(s, choose)
      assert text(fresh(fn -> get(s) end), "#current") =~ "Blue"
      assert fresh(fn -> post(s, "en", choose) end).status == 200
      assert [%{declaration_id: ^id}] = rows(ProfileSelection, party)
      assert rights(party) == before
    end)
  end

  test "AC017/036/057/070 B-R refresh sees committed winner, suppression defeats a waiting request" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      s = session(party, purchase)
      saved = post(s, "en", form(get(s), "save", @fields))
      choose = form(saved, "choose")
      {200, current} = contend(fn -> post(s, "en", choose).status end, fn -> get(s) end)
      assert text(current, "#current") =~ "Blue"
      next = form(current, "continue")
      stale = form(current, "save", @fields)

      assert {:ok, 404} =
               contend(fn -> restrict(party, :deletion) end, fn -> post(s, "en", stale).status end)

      assert handoff(s, "en", next).status == 404
      for params <- [choose, stale], do: assert(post(s, "en", params).status == 404)
      assert get(s).status == 404
      assert rows(Declaration, party) == []
      assert rows(ProfileSelection, party) == []
    end)
  end

  test "AC036/057 withdrawal withholds the surface and all pending actions" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      s = session(party, purchase)
      save = form(get(s), "save", @fields)
      choice = form(post(s, "en", save), "choose")
      assert :ok = restrict(party, :withdrawal)
      assert get(s).status == 404
      assert post(s, "en", choice).status == 404
      assert post(s, "en", save).status == 404
      assert rows(Declaration, party) == []
    end)
  end

  test "AC072 missing approved variant never falls back or writes" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      s = session(party, purchase)
      save = form(get(s), "save", @fields)
      assert get(s, "fr").status == 404
      Process.put({NewYouWeb.DeclaredProfileCopy, :unavailable}, "en")
      assert %{status: 404, resp_body: ""} = get(s)
      assert post(s, "en", save).status == 404
      assert get(s, "af").status == 200
      assert rows(Declaration, party) == []
    end)
  end

  defp discard_response(s, params) do
    parent = P805.scalar("SELECT pg_backend_pid()")

    {:discarded, pid} =
      fresh(fn ->
        %{status: 200} = post(s, "en", params)
        {:discarded, P805.scalar("SELECT pg_backend_pid()")}
      end)

    refute pid == parent
  end

  defp fresh(fun), do: Task.await(P805.independent_fixture_task(fun), 10_000)

  defp session(party, purchase) do
    _ = Plug.CSRFProtection.get_csrf_token()

    %{
      identity_session_id: party.credentials.session_id,
      identity_token: party.credentials.token,
      declaration_purchase_id: purchase,
      _csrf_token: Plug.CSRFProtection.dump_state()
    }
  end

  defp get(s, locale \\ "en"), do: request(s, :get, "/temperament/#{locale}", %{})

  defp handoff(s, locale, params),
    do: request(s, :post, "/temperament/#{locale}/continue", params)

  defp post(s, locale, params), do: request(s, :post, "/temperament/#{locale}", params)

  defp request(s, method, url, params) do
    method
    |> Plug.Test.conn(url, params)
    |> Plug.Test.init_test_session(s)
    |> Plug.Conn.put_private(:plug_skip_csrf_protection, false)
    |> NewYouWeb.Endpoint.call([])
  end

  defp form(page, id, params \\ %{}) do
    assert page.status == 200

    for key <- ~w(_csrf_token intent), into: params do
      [value] = controls(page, "##{id} input[name=#{key}]") |> LazyHTML.attribute("value")
      {key, value}
    end
  end

  defp controls(page, selector),
    do: page.resp_body |> LazyHTML.from_document() |> LazyHTML.query(selector)

  defp text(page, selector), do: controls(page, selector) |> LazyHTML.text() |> String.trim()
end
