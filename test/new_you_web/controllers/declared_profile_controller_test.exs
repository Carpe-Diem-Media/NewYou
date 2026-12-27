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

  test "AC067 unbound discovery has a fixed statement budget even with a contested Plan and many sources" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      unbound = Map.delete(session(party, purchase), :declaration_purchase_id)
      assert get(unbound).status == 200
      disputed = PaidFixtureBundle.grant_unrelated_plan!(party)
      contest(disputed)

      assert {:ok, [%{purchase_id: ^purchase}]} =
               NewYou.Entitlements.plan_rights(party.credentials)

      assert get(session(party, disputed.purchase_id)).status == 404
      assert get(unbound).status == 200

      third = PaidFixtureBundle.grant_unrelated_plan!(party)
      {small, initial} = count_statements(fn -> get(unbound) end)
      assert small.status == 404
      assert initial in 1..9

      # Even a lone visible right cannot establish uniqueness once the
      # discovery window is full. An explicitly bound source still works.
      contest(third)

      assert {:ok, [%{purchase_id: ^purchase}]} =
               NewYou.Entitlements.plan_rights(party.credentials)

      assert get(unbound).status == 404
      assert get(session(party, purchase)).status == 200

      for _ <- 1..7, do: PaidFixtureBundle.grant_unrelated_plan!(party)
      before = rights(party)
      assert length(elem(before, 0)) == 10
      {many, expanded} = count_statements(fn -> get(unbound) end)
      assert many.status == 404
      assert expanded == initial
      assert rows(Declaration, party) == []
      assert rows(ProfileSelection, party) == []
      assert rights(party) == before
    end)
  end

  # Trace arities only so this proof can count database statements without
  # enabling query telemetry or collecting statement parameters.
  defp count_statements(request) do
    caller = self()
    collector = spawn(fn -> collect_statement_count(caller, 0) end)
    session = :trace.session_create(:declaration_entry_budget, collector, [])

    try do
      for action <- [:prepare_execute, :execute] do
        assert 1 == :trace.function(session, {DBConnection, action, 4}, true, [])
      end

      assert 1 == :trace.process(session, caller, true, [:call, :arity])
      response = request.()
      delivered = :trace.delivered(session, caller)
      assert_receive {:trace_delivered, ^caller, ^delivered}, 2_000
      send(collector, :report)
      assert_receive {:statement_count, ^collector, count}, 2_000
      {response, count}
    after
      :trace.session_destroy(session)
      Process.exit(collector, :kill)
    end
  end

  defp collect_statement_count(caller, count) do
    receive do
      {:trace, ^caller, :call, {DBConnection, _, 4}} ->
        collect_statement_count(caller, count + 1)

      :report ->
        send(caller, {:statement_count, self(), count})
    end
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

  test "AC043 Bandit stop metadata excludes rejected, malformed and accepted declaration transport" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      before = rights(party)
      s = session(party, purchase)
      fields = form(get(s), "save", @fields)
      body = URI.encode_query(fields)
      marker = "private-" <> uuid()
      needles = [marker, fields["intent"], fields["_csrf_token"], s.identity_token, purchase]
      # Bandit includes plug options in metadata. Pass only a fixture PID.
      fixture = start_supervised!({Agent, fn -> s end})

      server =
        start_supervised!(
          {Bandit, plug: {__MODULE__.Transport, fixture}, ip: {127, 0, 0, 1}, port: 0}
        )

      {:ok, {_, port}} = ThousandIsland.listener_info(server)
      handler = make_ref()

      :ok =
        :telemetry.attach(
          handler,
          [:bandit, :request, :stop],
          &__MODULE__.stop/4,
          {self(), port, needles}
        )

      request = fn method, path, type, payload ->
        response =
          Req.request!(
            method: method,
            url: "http://127.0.0.1:#{port}" <> path,
            headers: [{"content-type", type}, {"x-private", marker}, {"connection", "close"}],
            body: payload,
            retry: false,
            redirect: false
          )

        status = response.status
        assert_receive {:stop, ^port, pid, ^status, leaked}, 2_000
        refute pid == self()
        {response, leaked}
      end

      form_type = "application/x-www-form-urlencoded"

      try do
        # A deliberately unsanitized control must trip the same HTTP detector.
        assert {%{status: 204}, true} = request.(:get, "/control", form_type, "")

        {entry, leaked} = request.(:get, "/temperament/en", form_type, "")
        refute leaked
        assert entry.status == 200
        assert [_ | _] = entry.headers["set-cookie"]
        assert entry.body =~ ~s(id="save")

        for {method, path, type, payload, expected} <- [
              {:post, "/temperament/en?raw=" <> marker, form_type, body, 404},
              {:get, "/temperament/af?raw=" <> marker, form_type, "", 404},
              {:post, "/temperament/xx", form_type, body, 404},
              {:post, "/temperament/en/" <> marker, form_type, body, 404},
              {:post, "/temperament/en/", form_type, body, 404},
              {:put, "/temperament/en", form_type, body, 404},
              {:post, "/temperament/en", form_type, body <> "&raw=%FF" <> marker, 400},
              {:post, "/temperament/en", "application/json", "{" <> marker, 400},
              {:post, "/temperament/en", form_type, "intent=" <> marker, 403},
              {:post, "/temperament/en", form_type, body <> "&raw=" <> marker, 404},
              {:post, "/temperament/en", form_type, body, 200}
            ] do
          {response, leaked} = request.(method, path, type, payload)
          refute leaked, "Bandit stop retained protected transport for #{method} (#{expected})"
          assert response.status == expected
          assert response.headers["cache-control"] == ["no-store"]
          assert response.headers["referrer-policy"] == ["no-referrer"]
          refute response.body =~ marker

          if expected == 200 do
            assert response.body =~ "Blue"
            assert [_ | _] = response.headers["set-cookie"]
            assert [_] = rows(Declaration, party)
          else
            assert rows(Declaration, party) == []
          end

          assert rows(ProfileSelection, party) == []
        end

        assert rights(party) == before
      after
        :telemetry.detach(handler)
      end
    end)
  end

  def stop(_, _, %{conn: %{port: port, status: status}} = metadata, {owner, port, needles}) do
    leaked = :binary.match(:erlang.term_to_binary(metadata), needles) != :nomatch
    send(owner, {:stop, port, self(), status, leaked})
  end

  def stop(_, _, _, _), do: :ok

  defmodule Transport do
    @behaviour Plug
    def init(opts), do: opts
    def call(%{request_path: "/control"} = conn, _), do: Plug.Conn.send_resp(conn, 204, "")

    def call(conn, fixture) do
      Ecto.Adapters.SQL.Sandbox.unboxed_run(NewYou.Repo, fn ->
        conn
        |> Plug.Test.init_test_session(Agent.get(fixture, & &1))
        |> NewYouWeb.Endpoint.call([])
      end)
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
