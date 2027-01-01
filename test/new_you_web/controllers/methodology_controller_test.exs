defmodule NewYouWeb.MethodologyControllerTest do
  use ExUnit.Case, async: false
  import NewYou.CandidateFixtures
  alias NewYou.Proof.P805
  alias NewYou.Proof.MethodologyWithdrawalMarker
  alias NewYou.Temperament
  alias NewYou.Identity.IdentityGrant

  test "AC051/055 copy is bound to both historical sources and separate TEST approval" do
    root = "docs/delivery/content-evidence/copy/evidence/"
    packet = File.read!(root <> "FP003_METHODOLOGY_OPERATOR_COPY_APPROVED_v0.1.0.json")
    assert hash(packet) == "19dc04bf5d94ef4ebd3df8dea6e3d6df57b286740d14562d391095722014cc81"
    approval = Jason.decode!(packet)

    for {name, digest} <- approval["source_candidate"]["files_sha256"] do
      source = File.read!(root <> "sources/" <> name)
      assert hash(source) == digest

      if String.ends_with?(name, ".json") do
        assert Jason.decode!(source)["copy_items"] == approval["copy_items"]
      end
    end

    for item <- approval["copy_items"], locale <- ~w(en af) do
      assert hash(item[locale]["text"]) == item[locale]["sha256"]
    end
  end

  test "AC001/004/005/018/034/042/051/063/076/081 actual scoped lifecycle and exact preview" do
    fixture(fn f ->
      author = session(f.writer)
      reviewer = session(f.methodology)
      publisher = session(f.publisher)
      empty = open(author, :author)
      assert text(empty) =~ "No versions"
      create = form(empty, "create")
      first = post(author, create)
      digest = text(first, "#digest")
      assert byte_size(digest) == 64
      assert text(post(author, create), "#digest") == digest

      for scope <- ~w(methodology content en af editorial)a do
        page = open(reviewer, scope)
        assert text(page, "#review-input") =~ if(scope == :af, do: "Toets", else: "Test")
        assert text(page, "#digest") == digest
        assert text(open(publisher, :publish)) =~ "Required approval missing"
        refute open(publisher, :publish).resp_body =~ ~s(id="publish")
        review = form(page, "record")
        assert post(author, review).status == 403
        recorded = post(reviewer, review)
        assert text(recorded) =~ "Review recorded"
        approval = form(recorded, "approve")
        assert text(post(reviewer, approval)) =~ "Approval recorded"
        refute text(post(reviewer, approval)) =~ "The action failed"
      end

      pre = open(publisher, :publish)
      publish = form(pre, "publish")
      assert post(publisher, Map.put(publish, "role", "author")).status == 403
      assert {:error, _} = Temperament.eligible_version(f.author.id, "en")
      published = post(publisher, publish)
      assert text(published) =~ "Eligible for synthetic test use"
      assert text(post(publisher, publish)) =~ "Publication recorded"

      assert {:ok, %{binding: %{digest: ^digest}}} =
               Temperament.eligible_version(f.author.id, "af")

      preview = form(published, "preview-action")
      assert text(post(publisher, preview), "#preview") =~ "One"
      assert post(publisher, preview, "af").status == 403
      af = open(publisher, :publish, "af")
      af_text = text(post(publisher, form(af, "preview-action"), "af"), "#preview")
      assert af_text =~ "Toets"
      refute af_text =~ "One"
      next = post(author, form(first, "successor"))
      refute text(next, "#digest") == digest
      assert text(post(author, form(next, "version-1")), "#digest") == digest
      retired = post(publisher, form(published, "retire"))
      assert text(retired) =~ "Retired"
      assert text(post(publisher, preview), "#preview") == ""
      assert text(post(publisher, form(retired, "withdraw"))) =~ "Withdrawn"
      assert text(post(publisher, publish)) =~ "Withdrawn"
      assert {:error, _} = Temperament.eligible_version(f.author.id, "en")
    end)
  end

  test "AC001/033/042/055 revoked actor and stale locale never receive an approved preview" do
    fixture(fn f ->
      c = approved(f, package())
      assert {:ok, _} = Temperament.publish_candidate(f.publisher, c)
      s = session(f.publisher)
      page = open(s, :publish)
      assert Plug.Conn.get_resp_header(page, "cache-control") == ["no-store"]
      assert page.assigns == %{}
      refute page.resp_body =~ f.publisher.grant_id
      refute page.resp_body =~ f.author.id
      preview = form(page, "preview-action")
      assert post(s, Map.delete(preview, "_csrf_token")).status == 403
      assert post(s, %{preview | "intent" => "latest"}).status == 403
      assert get(s, "de").status == 404
      assert get(%{}, "en").status == 403
      revoke(f.af, f.signer)
      stale = post(s, preview)
      assert text(stale) =~ "Not eligible for current use"
      assert text(stale, "#preview") == ""
      revoke(f.publisher, f.signer)
      assert post(s, preview).status == 403
      assert get(s, "en").status == 403
    end)
  end

  test "AC042/049 exact disclosure requires committed admission before returning any payload" do
    fixture(fn f ->
      c = approved(f, package())
      assert {:ok, _} = Temperament.publish_candidate(f.publisher, c)
      s = session(f.publisher)
      preview = form(open(s, :publish), "preview-action")

      P805.with_rejected_insert("audit_assessment_disclosures", fn reached ->
        denied = post(s, preview)
        assert reached.()
        assert denied.status == 403
        refute denied.resp_body =~ "One"
      end)

      assert text(post(s, preview), "#preview") =~ "One"
      require Ash.Query

      assert [event] =
               Ash.Query.filter(NewYou.Audit.AssessmentDisclosure, candidate_id == ^c.id)
               |> Ash.read!(authorize?: false)

      assert event.grant_id == f.publisher.grant_id
      assert event.digest == c.digest
      assert event.locale == "en"
      assert outcome(event).observation == :response_sent
      assert event.field_set == :approved_preview
      assert text(open(session(f.en), :en, "af")) =~ "Die goedgekeurde"
    end)
  end

  test "AC081 unconfirmed response after review commit recovers the exact decision" do
    fixture(fn f ->
      {:ok, c} = Temperament.create_candidate(f.writer, package(), Ecto.UUID.generate())
      s = session(f.methodology)
      review = form(open(s, :methodology), "record")
      assert [input] = admissions(c)
      assert input.field_set == :review_input
      assert outcome(input).observation == :response_sent

      recovery =
        P805.with_rejected_insert("audit_assessment_disclosures", fn reached ->
          response = post(s, review)
          assert reached.()
          assert response.status == 503
          assert text(response) =~ "The outcome has not been confirmed"
          refute response.resp_body =~ "Review recorded"
          form(response, "recover")
        end)

      confirmed = post(s, recovery)
      assert text(confirmed) =~ "Review recorded"
      assert text(post(s, form(confirmed, "approve"))) =~ "Approval recorded"

      assert {:ok, successor} =
               Temperament.create_candidate(f.writer, package(2), Ecto.UUID.generate())

      assert text(open(s, :methodology), "#digest") == successor.digest
      recovered = post(s, recovery)
      assert text(recovered, "#digest") == c.digest
      assert text(recovered) =~ "Approval recorded"
      refute recovered.resp_body =~ ~s(id="approve")
      assert post(session(f.writer), recovery).status == 403
      assert text(post(s, recovery), "#digest") == c.digest
    end)
  end

  test "AC076 earlier versions remain reachable through bounded discovery" do
    fixture(fn f ->
      for version <- 1..21 do
        assert {:ok, _} =
                 Temperament.create_candidate(f.writer, package(version), Ecto.UUID.generate())
      end

      s = session(f.writer)
      page = open(s, :author)
      second = post(s, form(page, "version-2"))
      first = post(s, form(second, "version-1"))
      {:ok, digest} = Temperament.CandidatePackage.validate(package())
      assert text(first, "#digest") == digest
      refute first.resp_body =~ ~s(id="successor")
    end)
  end

  test "AC005 stale first-create cannot silently create a successor" do
    fixture(fn f ->
      s = session(f.writer)
      stale = form(open(s, :author), "create")
      first = post(s, form(open(s, :author), "create"))
      post(s, stale)
      assert text(open(s, :author), "#digest") == text(first, "#digest")
    end)
  end

  test "AC042/081 Audit denial rolls back and a lost publication response recovers on read" do
    fixture(fn f ->
      c = approved(f, package())
      s = session(f.publisher)
      page = open(s, :publish)
      action = form(page, "publish")
      [token] = controls(page, "#publish") |> LazyHTML.attribute("data-recovery")
      recover = %{action | "intent" => token}

      P805.with_rejected_insert("audit_assessment_publications", fn reached ->
        failed = post(s, action)
        assert reached.()
        assert text(failed) =~ "The action failed"
        assert text(failed) =~ "Not published"
      end)

      assert {:error, _} = Temperament.eligible_version(f.author.id, "en")
      _discarded = post(s, action)
      assert text(open(s, :publish)) =~ "Eligible for synthetic test use"
      assert {:ok, _} = Temperament.create_candidate(f.writer, package(2), Ecto.UUID.generate())
      recovered = post(s, recover)
      assert text(recovered, "#digest") == c.digest
      assert text(recovered, "[role=alert]") == ""
      assert text(recovered) =~ "Eligible for synthetic test use"
      assert {:ok, %{binding: ^c}} = Temperament.eligible_version(f.author.id, "en")
    end)
  end

  test "AC033/018 PostgreSQL orders exact operator preview against withdrawal in both directions" do
    for first <- [:read, :withdraw] do
      fixture(fn f ->
        c = approved(f, package())
        assert {:ok, _} = Temperament.publish_candidate(f.publisher, c)
        access = Map.put(f.publisher, :scope, :publish)
        read = fn -> Temperament.Operator.read(access, Map.delete(c, :reviews), "en", :status) end
        withdraw = fn -> Temperament.withdraw_candidate(f.publisher, c) end

        if first == :read do
          assert {{:ok, %{preview: true}}, {:ok, :withdrawn}} =
                   NewYou.Proof.DeclarationFixtures.contend(read, withdraw)
        else
          assert {{:ok, :withdrawn}, {:ok, %{preview: false, state: :withdrawn}}} =
                   NewYou.Proof.DeclarationFixtures.contend(withdraw, read)
        end

        assert {:ok, %{preview: false}} = read.()
      end)
    end
  end

  for {scope, action} <- [methodology: "record", af: "approve"] do
    test "MG-333-02 recovers #{scope} #{action} when publication pins another grant" do
      fixture(fn f ->
        binding = approved(f, package())
        reviewer = NewYou.Proof.P813HoldFixture.factor_member()
        assert {:ok, :ok} = NewYou.Proof.P813HoldFixture.step_up(reviewer, :assessment_review)
        grant = access(reviewer, f.author, f.signer, unquote(scope))
        s = session(grant)
        page = open(s, unquote(scope))
        record = form(page, "record")

        command =
          if unquote(action) == "record" do
            record
          else
            form(post(s, record), "approve")
          end

        recovery =
          P805.with_rejected_insert("audit_assessment_disclosures", fn reached ->
            unknown = post(s, command)
            assert reached.()
            assert text(unknown) =~ "The outcome has not been confirmed"
            form(unknown, "recover")
          end)

        scope = unquote(scope)
        access = Map.put(grant, :scope, scope)
        target = Map.delete(binding, :reviews)
        pinned = binding.reviews[Atom.to_string(scope)]
        assert {:ok, before} = Temperament.Operator.read(access, target, "en", :status)
        {state, original} = before.decisions[scope]
        assert state == unquote(if action == "record", do: :recorded, else: :approved)
        refute original == pinned

        assert {:ok, ^binding} = Temperament.publish_candidate(f.publisher, binding)

        assert {:ok, %{confirmed: false, decisions: %{^scope => {:approved, ^pinned}}}} =
                 Temperament.Operator.read(access, target, "en", {:recover, {:record, pinned}})

        recovered = post(s, recovery)
        assert recovered.status == 200
        assert text(recovered, "#digest") == binding.digest
        assert text(recovered, "[role=alert]") == ""
        assert {:ok, %{binding: ^binding}} = Temperament.eligible_version(f.author.id, "af")
        revoke(grant, f.signer)
        assert post(s, recovery).status == 403
      end)
    end
  end

  test "MG-333-02 recovery cannot confirm another review request on the same version" do
    fixture(fn f ->
      {:ok, _} = Temperament.create_candidate(f.writer, package(), Ecto.UUID.generate())
      s = session(f.methodology)
      page = open(s, :methodology)
      [token] = controls(page, "#record") |> LazyHTML.attribute("data-recovery")
      recovery = %{form(page, "record") | "intent" => token}
      other = form(open(s, :methodology), "record")
      assert text(post(s, other)) =~ "Review recorded"
      recovered = post(s, recovery)
      assert text(recovered, "[role=alert]") =~ "The outcome has not been confirmed"
      assert text(recovered) =~ "Review recorded"
    end)
  end

  test "MG-333-02 a timed-out create can only inspect its own immutable result" do
    fixture(fn f ->
      s = session(f.writer)
      page = open(s, :author)
      create = form(page, "create")
      [token] = controls(page, "#create") |> LazyHTML.attribute("data-recovery")
      recovery = %{create | "intent" => token}
      assert post(s, recovery).status == 403
      assert text(open(s, :author)) =~ "No versions"
      first = post(s, create)
      second = post(s, form(first, "successor"))
      recovered = post(s, recovery)
      assert text(recovered, "#digest") == text(first, "#digest")
      refute text(recovered, "#digest") == text(second, "#digest")
      assert text(open(s, :author), "#digest") == text(second, "#digest")
    end)
  end

  test "MG-333-01 interrupted settlement leaves a recoverable exact obligation" do
    fixture(fn f ->
      c = approved(f, package())
      assert {:ok, _} = Temperament.publish_candidate(f.publisher, c)
      s = session(f.publisher)
      preview = form(open(s, :publish), "preview-action")

      P805.with_rejected_insert("audit_assessment_disclosure_outcomes", fn reached ->
        assert text(post(s, preview), "#preview") =~ "One"
        assert reached.()
      end)

      [event] = admissions(c)
      assert is_nil(outcome(event))
      assert {:ok, [id]} = NewYou.Audit.pending_assessment_disclosures(c.id)
      assert id == event.id

      recover = fn -> NewYou.Audit.settle_assessment_disclosure(id, :unknown) end

      assert {{:ok, settled}, {:ok, replay}} =
               NewYou.Proof.DeclarationFixtures.contend(recover, recover)

      assert settled == replay
      assert Enum.sort(Map.keys(settled)) == [:disclosure_id, :observation, :recorded_at]
      assert settled.disclosure_id == event.id
      assert settled.observation == :unknown
      assert {:ok, []} = NewYou.Audit.pending_assessment_disclosures(c.id)
      assert {:error, _} = NewYou.Audit.settle_assessment_disclosure(id, :response_sent)
      assert Map.take(outcome(event), Map.keys(settled)) == settled
      assert [^event] = admissions(c)
    end)
  end

  test "MG-333-01 an interrupted disclosure survives the originating connection" do
    fixture(fn f ->
      c = approved(f, package())
      assert {:ok, _} = Temperament.publish_candidate(f.publisher, c)
      access = Map.put(f.publisher, :scope, :publish)

      task =
        P805.independent_fixture_task(fn ->
          {:ok, %{admission_id: id, payload: %{locale: "af"}}} =
            Temperament.Operator.read(access, Map.delete(c, :reviews), "af", :preview)

          id
        end)

      id = Task.await(task)

      {program, args} =
        NewYou.Proof.FreshMix.command(["run", "--no-compile", "test/proof/well333_restart.exs"])

      payload = Jason.encode!(%{candidate: c.id, admission: id})

      assert %{status: :ok, cleanup: :confirmed, marker: :s1_completed} =
               NewYou.Proof.P815Port.run(program, args, payload, 60_000)

      assert {:ok, %{disclosure_id: ^id, observation: :unknown}} =
               NewYou.Audit.settle_assessment_disclosure(id, :unknown)

      assert {:ok, []} = NewYou.Audit.pending_assessment_disclosures(c.id)
    end)
  end

  test "MG-333-03 a preview rechecks assurance after waiting for the candidate FK" do
    fixture(fn f ->
      c = approved(f, package())
      assert {:ok, _} = Temperament.publish_candidate(f.publisher, c)
      s = session(f.publisher)
      intent = form(open(s, :publish), "preview-action")

      session =
        Ash.get!(NewYou.Identity.Session, f.publisher.credentials.session_id, authorize?: false)

      deadline = DateTime.add(DateTime.utc_now(), 2)

      Ash.update!(session, %{step_up_expires_at: deadline},
        action: :set_step_up,
        authorize?: false
      )

      lock = fn -> Ash.get!(Temperament.Candidate, c.id, authorize?: false, lock: :for_update) end

      wait = fn ->
        now = DateTime.utc_now()
        assert DateTime.before?(now, deadline)
        Process.sleep(DateTime.diff(deadline, now, :millisecond) + 5)
      end

      {_, denied} =
        NewYou.Proof.DeclarationFixtures.contend(lock, fn -> post(s, intent) end, wait)

      assert denied.status == 403
      refute denied.resp_body =~ "One"
      assert admissions(c) == []
    end)
  end

  test "MG-333-03 audited preview and withdrawal serialize before release in both orders" do
    for first <- [:preview, :withdraw] do
      fixture(fn f ->
        c = approved(f, package())
        assert {:ok, _} = Temperament.publish_candidate(f.publisher, c)
        s = session(f.publisher)
        intent = form(open(s, :publish), "preview-action")
        preview = fn -> post(s, intent) end
        withdrawal = fn -> Temperament.withdraw_candidate(f.publisher, c) end
        unseen = fn -> assert admissions(c) == [] end

        if first == :preview do
          holder = fn barrier -> at_admission(barrier, preview) end

          assert {page, {:ok, :withdrawn}} =
                   NewYou.Proof.DeclarationFixtures.contend_at_commit(holder, withdrawal, unseen)

          assert text(page, "#preview") =~ "One"
          assert [event] = admissions(c)
          assert event.field_set == :approved_preview
          assert event.digest == c.digest
          assert event.grant_id == f.publisher.grant_id
          assert outcome(event).observation == :response_sent
        else
          assert {{:ok, :withdrawn}, page} =
                   NewYou.Proof.DeclarationFixtures.contend(withdrawal, preview, unseen)

          assert text(page) =~ "Withdrawn"
          assert text(page, "#preview") == ""
          assert_withdrawal_hidden(page, admissions(c))
          assert_inert_withdrawal_copy(page, admissions(c))
        end

        before = admissions(c)
        stale = preview.()
        assert text(stale) =~ "Withdrawn"
        assert text(stale, "#preview") == ""
        assert admissions(c) == before
      end)
    end
  end

  test "withdrawal classification survives credential redaction without exposing input" do
    page = %{resp_body: ~s(<input name="_csrf_token" value="synthetic-canary-One">)}

    failure =
      assert_raise NewYou.Proof.FixtureFailure, fn ->
        P805.with_credential_fixture(fn -> assert_withdrawal_hidden(page, []) end)
      end

    assert failure.detail == "withdrawal marker in csrf_value, admission absent"
    refute Exception.message(failure) =~ "synthetic-canary"

    rejected =
      assert_raise NewYou.Proof.FixtureFailure, fn ->
        P805.with_credential_fixture(fn ->
          flunk("withdrawal marker in csrf_value, admission absent synthetic-canary")
        end)
      end

    assert rejected.detail == nil
    refute Exception.message(rejected) =~ "synthetic-canary"
  end

  defp assert_withdrawal_hidden(page, events),
    do: MethodologyWithdrawalMarker.assert_hidden!(page.resp_body, events)

  defp assert_inert_withdrawal_copy(page, events) do
    # Only the verified actual rendered intent value bytes are changed in this
    # in-memory copy. Never submit, persist or emit the response or credentials.
    copy = MethodologyWithdrawalMarker.inert_copy!(page.resp_body)
    assert MethodologyWithdrawalMarker.raw_location(copy) == :intent_value
    assert MethodologyWithdrawalMarker.location(copy) == :absent
    assert :ok = MethodologyWithdrawalMarker.assert_hidden!(copy, events)

    mixed = String.replace(copy, "</main>", "<p>One</p></main>", global: false)
    assert MethodologyWithdrawalMarker.location(mixed) == :body_text

    assert_raise ExUnit.AssertionError, fn ->
      MethodologyWithdrawalMarker.assert_hidden!(copy, [:synthetic_admission])
    end
  end

  defp at_admission(barrier, preview) do
    id = make_ref()
    event = [:ash, Ash.Domain.Info.short_name(NewYou.Audit), :create, :stop]
    :ok = :telemetry.attach(id, event, &__MODULE__.hold_admission/4, {self(), barrier})

    try do
      preview.()
    after
      :telemetry.detach(id)
    end
  end

  def hold_admission(_, _, %{resource: NewYou.Audit.AssessmentDisclosure}, {pid, barrier})
      when pid == self(), do: barrier.()

  def hold_admission(_, _, _, _), do: :ok

  defp admissions(c) do
    require Ash.Query

    Ash.Query.filter(NewYou.Audit.AssessmentDisclosure, candidate_id == ^c.id)
    |> Ash.read!(authorize?: false)
  end

  defp outcome(event) do
    Ash.get!(NewYou.Audit.AssessmentDisclosureOutcome, event.id,
      authorize?: false,
      not_found_error?: false
    )
  end

  defp hash(bytes), do: :crypto.hash(:sha256, bytes) |> Base.encode16(case: :lower)
  defp fixture(fun), do: P805.with_credential_fixture(fn -> fun.(with_publisher(parties())) end)

  defp revoke(access, signer) do
    Ash.get!(IdentityGrant, access.grant_id, authorize?: false)
    |> Ash.update!(%{actor_id: signer.id, reason_code: :security_review},
      action: :revoke,
      authorize?: false
    )
  end

  defp session(%{credentials: c}) do
    Plug.CSRFProtection.get_csrf_token()

    %{
      identity_session_id: c.session_id,
      identity_token: c.token,
      _csrf_token: Plug.CSRFProtection.dump_state()
    }
  end

  defp open(s, scope, locale \\ "en"), do: post(s, form(get(s, locale), "open-#{scope}"), locale)
  defp get(s, locale), do: request(s, :get, locale, %{})
  defp post(s, params, locale \\ "en"), do: request(s, :post, locale, params)

  defp request(s, method, locale, params) do
    Plug.Test.conn(method, "/operations/methodology/" <> locale, params)
    |> Plug.Test.init_test_session(s)
    |> Plug.Conn.put_private(:plug_skip_csrf_protection, false)
    |> NewYouWeb.Endpoint.call([])
  end

  defp form(page, id) do
    assert page.status == if(id == "recover", do: 503, else: 200)

    for key <- ~w(_csrf_token intent), into: %{} do
      [value] = controls(page, "##{id} input[name=#{key}]") |> LazyHTML.attribute("value")
      {key, value}
    end
  end

  defp controls(page, selector),
    do: page.resp_body |> LazyHTML.from_document() |> LazyHTML.query(selector)

  defp text(page, selector \\ "main"),
    do: controls(page, selector) |> LazyHTML.text() |> String.trim()
end
