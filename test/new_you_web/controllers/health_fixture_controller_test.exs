defmodule NewYouWeb.HealthFixtureControllerTest do
  use ExUnit.Case, async: false

  import NewYou.Commerce.OfferFixtures, only: [proof: 1, uuid: 0]
  import NewYou.Proof.DeclarationFixtures, only: [with_source: 2, rights: 1]
  alias NewYou.{Health, Identity}
  alias NewYou.Commerce.PaidFixtureBundle
  alias NewYou.Privacy.SyntheticSuppression
  alias NewYou.Proof.P805
  alias NewYou.Health.Assertion

  require Ash.Query

  @path "/health-fixture/"
  @csrf "_csrf_token"

  for locale <- ~w(en af) do
    test "committed capture, exact lost acknowledgement, language/device resume, no commercial effect in #{locale}" do
      locale = unquote(locale)
      other = if locale == "en", do: "af", else: "en"

      with_source(:plan, fn party, purchase ->
        assert get(session(party), locale).status == 404
        allow(party)
        before = rights(party)
        s = session(party)
        page = get(s, locale)
        assert page.status == 200
        assert attr(page, "html", "lang") == [locale]
        assert attr(page, "#field-1", "data-state") == ["missing"]
        assert attr(page, "#field-26", "data-state") == ["inactive"]
        assert attr(page, "#observe-26", "action") == []
        assert page.headers["cache-control"] == "private, no-store"
        assert page.headers["referrer-policy"] == "no-referrer"
        assert page.headers["content-security-policy"] =~ "default-src 'none'"
        refute page.body =~ purchase
        refute page.body =~ party.account_id
        abandoned = form(page, "observe-1", "present")
        assert get(s, other).status == 200
        assert rows(party) == []
        assert post(s, other, abandoned).status == 422

        # Committed independent connection; disregard the first transport reply.
        assert 200 == fresh(fn -> post(s, locale, abandoned).status end)
        assert [%{id: id, field_key: :birth_date_marker}] = rows(party)
        replay = post(s, locale, abandoned)
        assert replay.status == 200
        assert attr(replay, "#acknowledged", "role") == ["status"]
        assert [%{id: ^id}] = rows(party)

        assert {:ok, %{fields: %{birth_date_marker: :present}}} =
                 Health.intake_progress(party.credentials, purchase)

        resumed = get(s, other)
        assert attr(resumed, "#field-1", "data-state") == ["present"]
        assert attr(resumed, "html", "lang") == [other]
        assert attr(resumed, "#observe-1 select", "autocomplete") == ["off"]
        assert rights(party) == before
        refute replay.body =~ id
        refute replay.body =~ abandoned["intent"]
        assert rows(party) |> length() == 1
      end)
    end
  end

  test "independent same-value observations conflict, stale correction and conditional epoch never overwrite or revive" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      s = session(party)
      first = form(get(s), "observe-1", "present")
      second = form(get(s), "observe-1", "present")
      assert post(s, "en", first).status == 200
      conflict = post(s, "en", second)
      assert attr(conflict, "#field-1", "data-state") == ["conflict"]

      fix = form(conflict, "correct-1-1", "negative")
      stale = form(get(s), "correct-1-1", "unknown")
      # Same issued operation with a changed payload and distinct stale parent
      # correction both deny, without silently overwriting an independent fact.
      assert post(s, "en", fix).status == 200
      assert post(s, "en", Map.put(fix, "value", "unknown")).status == 409
      assert post(s, "en", stale).status == 409
      conflict = get(s)
      assert attr(conflict, "#field-1", "data-state") == ["conflict"]
      resolved = post(s, "en", form(conflict, "retract-1-1", nil))
      assert attr(resolved, "#field-1", "data-state") == ["negative"]

      active = post(s, "en", form(resolved, "observe-25", "present"))
      assert attr(active, "#field-26", "data-state") == ["missing"]
      old = form(active, "observe-26", "present")
      obsolete = form(get(s), "observe-26", "negative")
      assert post(s, "en", old).status == 200
      trigger = get(s)
      closed = post(s, "en", form(trigger, "correct-25-1", "negative"))
      assert attr(closed, "#field-26", "data-state") == ["inactive"]
      assert post(s, "en", obsolete).status == 409
      ack = post(s, "en", old)
      assert ack.status == 200
      assert attr(ack, "#field-26", "data-state") == ["inactive"]
      reopened = post(s, "en", form(get(s), "correct-25-1", "present"))
      assert attr(reopened, "#field-26", "data-state") == ["missing"]

      assert {:ok, %{fields: %{conditional_detail: :missing}}} =
               Health.intake_progress(party.credentials, purchase)
    end)
  end

  test "wrong actor, inactive purpose, ambiguous selection, CSRF, locale, malformed body and transport fail closed" do
    P805.with_fixture(fn ->
      PaidFixtureBundle.with_paid_bundle(fn %{recipient: party, payer: payer, accepted: accepted} ->
        assert get(session(party)).status == 404
        allow(party)
        allow(payer)
        s = session(party)
        page = get(s)
        valid = form(page, "observe-2", "present")
        marker = "private-fixture-" <> uuid()

        assert post(s, "en", Map.put(valid, @csrf, "invalid-csrf")).status == 403

        for response <- [
              get(%{}),
              get(session(payer)),
              get(Map.put(s, :identity_token, "expired")),
              get(s, "fr"),
              request(s, :get, @path <> "en?" <> marker, ""),
              request(s, :get, @path <> "en", marker),
              post(s, "af", valid),
              post(s, "en", Map.delete(valid, @csrf)),
              post(s, "en", Map.put(valid, "actor", marker)),
              post(s, "en", Map.put(valid, "value", marker)),
              post(s, "en", Map.put(valid, "intent", String.duplicate("a", 3000))),
              post(s, "en", Map.put(valid, "intent", String.duplicate("a", 5000))),
              request(s, :post, @path <> "en", URI.encode_query(valid) <> "&_method=GET"),
              request(s, :post, @path <> "en", URI.encode_query(valid) <> "&value=negative"),
              post(session(payer), "en", valid)
            ] do
          assert response.status in [403, 404, 413, 422]
          assert response.headers["cache-control"] == "private, no-store"
          refute response.body =~ marker
        end

        assert rows(party) == []
        assert rows(payer) == []

        assert post(s, "en", valid).status == 200
        pending = form(get(s), "observe-3", "negative")

        :ok =
          SyntheticSuppression.withdraw_health_storage(
            proof(%{
              scope: :withdraw_health_storage,
              subject_id: party.account_id
            })
          )

        assert get(s).status == 404
        assert post(s, "en", pending).status == 404
        assert post(s, "en", valid).status == 404
        assert rows(party) == []

        assert {:error, :health_unavailable} =
                 Health.intake_progress(party.credentials, accepted.purchase_id)
      end)
    end)
  end

  test "locked exact source context rejects mismatched payment or right on direct bound effect" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      assert {:ok, %{source: source}} = Health.intake_fixture_context(party.credentials, purchase)

      input = %{
        operation_id: uuid(),
        kind: :observation,
        effective_at: DateTime.utc_now(),
        field_key: :height,
        catalogue_version: :fixture_v1,
        value: :present
      }

      for key <- [:payment_id, :right_id, :recipient_id, :purchase_id] do
        assert {:error, :health_unavailable} =
                 Health.record_bound_intake_assertion(
                   party.credentials,
                   purchase,
                   Map.put(source, key, uuid()),
                   input
                 )
      end

      assert rows(party) == []

      assert {:ok, id} =
               Health.record_bound_intake_assertion(party.credentials, purchase, source, input)

      assert {:ok, ^id} =
               Health.record_bound_intake_assertion(party.credentials, purchase, source, input)

      assert [%{id: ^id}] = rows(party)

      assert {:error, :health_unavailable} =
               Health.record_bound_intake_assertion(
                 party.credentials,
                 purchase,
                 Map.put(source, :payment_id, uuid()),
                 input
               )
    end)
  end

  test "new independent Plan source prevents unbound selection without granting source choice" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      s = session(party)
      pending = form(get(s), "observe-1", "present")
      second = PaidFixtureBundle.grant_unrelated_plan!(party)
      refute second.purchase_id == purchase
      assert get(s).status == 404
      assert post(s, "en", pending).status == 404
      assert rows(party) == []
    end)
  end

  test "unique source disappeared or changed session cannot use an otherwise valid old token" do
    with_source(:plan, fn party, _purchase ->
      allow(party)
      s = session(party)
      token = form(get(s), "observe-1", "present")
      :ok = Identity.revoke_session(party.credentials)
      assert get(s).status == 404
      assert post(s, "en", token).status == 404
      assert rows(party) == []
    end)
  end

  test "endpoint and query telemetry stay redacted and a direct negative canary proves the observer" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      s = session(party)
      token = form(get(s), "observe-1", "present")
      marker = "private-fixture-" <> uuid()
      needles = [marker, purchase, party.account_id, s.identity_token, token["intent"]]

      events = [
        [:new_you, :repo, :query],
        [:phoenix, :endpoint, :start],
        [:phoenix, :endpoint, :stop],
        [:phoenix, :router_dispatch, :start]
      ]

      handler = make_ref()
      :ok = :telemetry.attach_many(handler, events, &__MODULE__.observe/4, {self(), needles})

      try do
        log =
          ExUnit.CaptureLog.capture_log(fn ->
            invalid = post(s, "en", Map.put(token, "value", marker))
            assert invalid.status == 422
            assert attr(invalid, "#operation-error", "role") == ["alert"]
            refute invalid.body =~ marker
            assert post(s, "en", token).status == 200
          end)

        assert :binary.match(log, needles) == :nomatch
        assert_received :observed_request
        refute_received {:leak, _}
        NewYou.Repo.query!("SELECT $1::text", [marker], log: false)
        assert_received {:leak, [:new_you, :repo, :query]}
      after
        :telemetry.detach(handler)
      end
    end)
  end

  test "actual Bandit stop excludes rejected and accepted private fixture transport" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      s = session(party)
      fields = form(get(s), "observe-1", "present")
      body = URI.encode_query(fields)
      marker = "private-fixture-" <> uuid()
      needles = [marker, fields["intent"], fields[@csrf], s.identity_token, purchase]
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

      type = "application/x-www-form-urlencoded"

      try do
        # Unscrubbed negative control proves the actual HTTP detector.
        assert {%{status: 204}, true} = request.(:get, "/control", type, "")

        for {method, route, content_type, payload, expected} <- [
              {:get, @path <> "en", type, "", 200},
              {:post, @path <> "en?raw=" <> marker, type, body, 404},
              {:get, @path <> "fr", type, "", 404},
              {:get, @path <> "en/" <> marker, type, "", 404},
              {:put, @path <> "en", type, body, 404},
              {:post, @path <> "en", "application/json", "{" <> marker, 404},
              {:post, @path <> "en", type, body <> "&raw=" <> marker, 404},
              {:post, @path <> "en", type, URI.encode_query(Map.put(fields, @csrf, marker)), 403},
              {:post, @path <> "en", type, URI.encode_query(Map.put(fields, "value", marker)),
               422},
              {:post, @path <> "en", type, body, 200}
            ] do
          {response, leaked} = request.(method, route, content_type, payload)

          refute leaked,
                 "Bandit stop retained private fixture transport for #{method} (#{expected})"

          assert response.status == expected
          assert response.headers["cache-control"] == ["private, no-store"]
          assert response.headers["referrer-policy"] == ["no-referrer"]
          refute response.body =~ marker
        end

        assert [_] = rows(party)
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

  def observe(event, _, metadata, {owner, needles}) do
    if self() == owner do
      if event == [:phoenix, :endpoint, :stop], do: send(owner, :observed_request)

      if :binary.match(:erlang.term_to_binary(metadata), needles) !=
           :nomatch,
         do: send(owner, {:leak, event})
    end
  end

  defp allow(party),
    do:
      assert(
        :ok =
          SyntheticSuppression.allow_health_storage(
            proof(%{scope: :allow_health_storage, subject_id: party.account_id})
          )
      )

  defp session(party) do
    _ = Plug.CSRFProtection.get_csrf_token()

    %{
      identity_session_id: party.credentials.session_id,
      identity_token: party.credentials.token,
      _csrf_token: Plug.CSRFProtection.dump_state()
    }
  end

  defp rows(party) do
    Assertion
    |> Ash.Query.filter(recipient_id == ^party.account_id)
    |> Ash.Query.sort(version: :asc)
    |> Ash.read!(authorize?: false)
  end

  defp fresh(callback), do: Task.await(P805.independent_fixture_task(callback), 10_000)
  defp get(s, locale \\ "en"), do: request(s, :get, @path <> locale, "")
  defp post(s, locale, params), do: request(s, :post, @path <> locale, URI.encode_query(params))

  defp request(s, method, path, body) do
    conn =
      Plug.Test.conn(method, path, body)
      |> Plug.Test.init_test_session(s)
      |> Plug.Conn.put_private(:plug_skip_csrf_protection, false)

    conn =
      if method == :post,
        do: Plug.Conn.put_req_header(conn, "content-type", "application/x-www-form-urlencoded"),
        else: conn

    returned = NewYouWeb.Endpoint.call(conn, [])
    {status, headers, body} = Plug.Test.sent_resp(returned)
    assert returned.resp_body == ""
    %{status: status, headers: Map.new(headers), body: body}
  end

  defp attr(page, selector, name),
    do:
      page.body
      |> LazyHTML.from_document()
      |> LazyHTML.query(selector)
      |> LazyHTML.attribute(name)

  defp form(page, id, value) do
    assert page.status == 200

    params =
      for key <- [@csrf, "intent"], into: %{} do
        [token] = attr(page, "##{id} input[name=#{key}]", "value")
        {key, token}
      end

    if is_nil(value), do: params, else: Map.put(params, "value", value)
  end
end
