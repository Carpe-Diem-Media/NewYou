defmodule NewYou.Temperament.CandidatesTest do
  use ExUnit.Case, async: false
  alias NewYou.Proof.{P805, P813HoldFixture}
  require Ash.Query
  alias NewYou.{Repo, Temperament}
  alias NewYou.Audit.{CandidateEvent, EvidenceObligation}
  alias NewYou.Content.AssessmentReview
  alias NewYou.Identity.{IdentityGrant, Session}
  alias NewYou.Temperament.{Candidate, CandidateReview, CandidateApproval}
  import NewYou.Proof.DeclarationFixtures, only: [contend: 2, contend: 3]
  @denied {:error, :unavailable}
  import NewYou.CandidateFixtures

  test "MG-328-02 policy revision requires a successor and fresh approval" do
    fixture(fn f ->
      %{id: id, digest: digest} = create(f)
      {:ok, %{id: request}} = Temperament.review_candidate(f.judge, id, package(), uuid())
      assert {:ok, _} = Temperament.approve_candidate(f.judge, request, digest)
      revised = revised_package()
      assert @denied = Temperament.create_candidate(f.writer, revised, id)
      assert @denied = Temperament.review_candidate(f.judge, id, revised, uuid())
      assert @denied = Temperament.create_candidate(f.writer, future_package(), uuid())

      assert {:ok, %{id: next, digest: other}} =
               Temperament.create_candidate(f.writer, %{revised | "version" => 2}, uuid())

      assert other != digest and next != id
      assert @denied = Temperament.approve_candidate(f.judge, request, other)
      assert @denied = Temperament.approve_candidate(f.judge, request, digest)
      assert [] = reviews(next)

      assert {:ok, %{id: fresh}} =
               Temperament.review_candidate(f.judge, next, %{revised | "version" => 2}, uuid())

      assert {:ok, _} = Temperament.approve_candidate(f.judge, fresh, other)
    end)
  end

  test "AC001 FI01: review and approval require independent current authority for the exact subject" do
    fixture(fn %{writer: writer, judge: judge} ->
      id = Ecto.UUID.generate()

      assert {:ok, %{id: ^id, digest: digest} = candidate} =
               Temperament.create_candidate(writer, package(), id)

      assert {:ok, ^candidate} = Temperament.create_candidate(writer, package(), id)

      assert {:error, :unavailable} =
               Temperament.create_candidate(judge, package(2), Ecto.UUID.generate())

      assert {:error, :unavailable} =
               Temperament.review_candidate(writer, id, package(), Ecto.UUID.generate())

      request = Ecto.UUID.generate()

      assert {:ok, %{id: ^request, scope: :methodology, digest: ^digest} = receipt} =
               Temperament.review_candidate(judge, id, package(), request)

      assert {:ok, ^receipt} = Temperament.review_candidate(judge, id, package(), request)
      assert {:error, :unavailable} = Temperament.approve_candidate(writer, request, digest)

      assert {:error, :unavailable} =
               Temperament.approve_candidate(judge, request, String.duplicate("0", 64))

      assert {:ok, ^receipt} = Temperament.approve_candidate(judge, request, digest)
      assert {:ok, ^receipt} = Temperament.approve_candidate(judge, request, digest)
    end)
  end

  test "AC034 FI02/03/04: separate language and editorial evidence cannot follow a material edit" do
    fixture(fn f ->
      %{id: id, digest: digest} = create(f)
      edited = put_in(package(), ["af", "q1", "text"], "Ander toets")
      assert @denied = Temperament.create_candidate(f.writer, edited, id)
      assert @denied = Temperament.review_candidate(f.judge, id, edited, uuid())
      assert @denied = AssessmentReview.review(f.judge, :methodology, id, package(), uuid())
      assert @denied = AssessmentReview.review(f.judge, :en, id, package(), uuid())
      assert [] = reviews(id)

      grants =
        for scope <- [:en, :af, :content, :editorial], into: %{} do
          {scope, access(f.reviewer, f.author, f.signer, scope)}
        end

      for {scope, actor} <- grants do
        request = uuid()

        assert {:ok, %{scope: ^scope, digest: ^digest} = review} =
                 AssessmentReview.review(actor, scope, id, package(), request)

        assert @denied = Temperament.approve_candidate(f.judge, request, digest)
        assert {:ok, ^review} = AssessmentReview.approve(actor, scope, request, digest)
      end

      assert [] = reviews(id)

      content =
        NewYou.Content.CandidateReview
        |> Ash.Query.filter(candidate_id == ^id)
        |> Ash.read!(authorize?: false)

      assert Enum.sort(Enum.map(content, & &1.scope)) == [:af, :content, :editorial, :en]
      english = Enum.find(content, &(&1.scope == :en))

      assert [%{review_id: rid}] =
               NewYou.Content.CandidateApproval
               |> Ash.Query.filter(review_id == ^english.id)
               |> Ash.read!(authorize?: false)

      assert rid == english.id
      assert {:ok, []} = Ash.read(NewYou.Content.CandidateReview, actor: f.reviewer.id)
      assert {:ok, []} = Ash.read(NewYou.Content.CandidateApproval, actor: f.reviewer.id)

      assert {:error, %Postgrex.Error{postgres: %{code: :check_violation}}} =
               Repo.query("UPDATE content_candidate_reviews SET scope = 'af' WHERE id=$1", [
                 Ecto.UUID.dump!(rid)
               ])

      assert {:error, %Postgrex.Error{postgres: %{code: :check_violation}}} =
               Repo.query(
                 "UPDATE content_candidate_approvals SET review_id=review_id WHERE review_id=$1",
                 [Ecto.UUID.dump!(rid)]
               )

      assert [] = approvals(rid)
      assert [:approved, :reviewed] = events(rid)
      assert @denied = AssessmentReview.approve(grants.af, :af, english.id, digest)
      assert @denied = AssessmentReview.approve(grants.en, :af, english.id, digest)

      assert {:ok, %{id: next}} =
               Temperament.create_candidate(f.writer, %{edited | "version" => 2}, uuid())

      assert @denied = AssessmentReview.approve(grants.en, :en, english.id, digest)
      assert @denied = Temperament.create_candidate(f.writer, package(), id)
      assert [] = reviews(next)
      assert %{subject: original, digest: ^digest} = Ash.get!(Candidate, id, authorize?: false)
      assert original == package()

      assert {:error, :content_scope_unavailable} =
               NewYou.Content.review_identity_reconciliation(f.reviewer.id, f.signer.id)

      assert {:error, :temperament_scope_unavailable} =
               Temperament.review_identity_reconciliation(f.author.id, f.signer.id)
    end)
  end

  test "MG-328-01 Content owns its evidence, rolls back on Audit failure and rechecks withdrawal" do
    fixture(fn f ->
      %{id: id, digest: digest} = create(f)
      actor = access(f.reviewer, f.author, f.signer, :af)
      request = uuid()
      review = fn -> AssessmentReview.review(actor, :af, id, package(), request) end
      approve = fn -> AssessmentReview.approve(actor, :af, request, digest) end
      assert @denied = Temperament.review_candidate(actor, id, package(), request)
      assert @denied = AssessmentReview.review(f.writer, :af, id, package(), request)

      P805.with_rejected_insert("audit_candidate_events", fn reached ->
        assert @denied = review.()
        assert reached.()
      end)

      assert [] = events(request)

      assert {:ok, nil} =
               Ash.get(NewYou.Content.CandidateReview, request, authorize?: false, error?: false)

      assert {:ok, receipt} = review.()
      assert {:ok, ^receipt} = review.()
      assert @denied = Temperament.approve_candidate(actor, request, digest)

      P805.with_rejected_insert("audit_candidate_events", fn reached ->
        assert @denied = approve.()
        assert reached.()
      end)

      assert [:reviewed] = events(request)

      assert [] =
               NewYou.Content.CandidateApproval
               |> Ash.Query.filter(review_id == ^request)
               |> Ash.read!(authorize?: false)

      assert {{:ok, ^receipt}, {:ok, ^receipt}} = contend(approve, approve)
      assert {%{state: :revoked}, @denied} = contend(fn -> revoke(actor, f.signer) end, approve)
      assert [:approved, :reviewed] = events(request)
      assert [] = reviews(id)
      assert [] = approvals(request)
    end)
  end

  test "AC001/004/055: no cross-target, pricing, self grant, unsupported source or ordinary Ash access" do
    fixture(fn f ->
      %{id: id} = create(f)

      assert @denied =
               Temperament.create_candidate(
                 f.writer,
                 %{package(2) | "source" => "genuine"},
                 uuid()
               )

      assert @denied =
               Temperament.review_candidate(
                 %{f.judge | author_id: f.signer.id},
                 id,
                 package(),
                 uuid()
               )

      assert @denied =
               Temperament.review_candidate(
                 %{f.judge | credentials: f.author.credentials},
                 id,
                 package(),
                 uuid()
               )

      support = P813HoldFixture.grant(f.reviewer, f.author, f.signer, :identity_lookup)

      assert @denied =
               Temperament.review_candidate(
                 %{f.judge | grant_id: support.id},
                 id,
                 package(),
                 uuid()
               )

      assert {:ok, []} = Ash.read(Candidate, actor: f.author.id)

      assert {:error, _} =
               Ash.create(CandidateApproval, %{review_id: uuid()},
                 action: :approve,
                 actor: f.author.id
               )

      grant = Ash.get!(IdentityGrant, f.judge.grant_id, authorize?: false)

      attrs =
        Map.take(grant, [
          :role,
          :scope,
          :subject_account_id,
          :target_account_id,
          :approver_account_id,
          :reason_code,
          :starts_at,
          :expires_at
        ])

      now = DateTime.utc_now()

      expired =
        Map.merge(attrs, %{
          role: :language_reviewer,
          scope: :af,
          starts_at: DateTime.add(now, -3600),
          expires_at: DateTime.add(now, -60)
        })

      expired =
        Ash.create!(IdentityGrant, expired,
          action: :provision_fixture_assessment,
          authorize?: false
        )

      assert @denied =
               AssessmentReview.review(
                 %{f.judge | grant_id: expired.id},
                 :af,
                 id,
                 package(),
                 uuid()
               )

      for change <- [
            %{subject_account_id: f.author.id},
            %{approver_account_id: f.reviewer.id, scope: :content, role: :content_reviewer},
            %{role: :pricing, scope: :pricing_approve}
          ] do
        assert {:error, _} =
                 Ash.create(IdentityGrant, Map.merge(attrs, change),
                   action: :provision_fixture_assessment,
                   authorize?: false
                 )
      end

      assert [] = reviews(id)
    end)
  end

  test "AC042/049 FI05: rejected audit writes roll back and a lost acknowledgement survives restart" do
    fixture(fn f ->
      %{id: id, digest: digest} = create(f)
      request = uuid()
      review = fn -> Temperament.review_candidate(f.judge, id, package(), request) end
      approve = fn -> Temperament.approve_candidate(f.judge, request, digest) end

      P805.with_rejected_insert("audit_candidate_events", fn reached ->
        assert @denied = review.()
        assert reached.()
      end)

      assert [] = reviews(id)
      assert @denied = approve.()
      assert {:ok, receipt} = review.()

      P805.with_rejected_insert("audit_candidate_events", fn reached ->
        assert @denied = approve.()
        assert reached.()
      end)

      assert [] = approvals(request)
      assert [:reviewed] = events(request)

      task =
        P805.independent_fixture_task(fn ->
          {:ok, _} = approve.()
          :ack_discarded
        end)

      assert :ack_discarded = Task.await(task)
      restart(request, f.judge, "current")
      assert {:ok, ^receipt} = approve.()
      assert [_] = approvals(request)
      assert [:approved, :reviewed] = events(request)
      assert {:ok, _} = Temperament.create_candidate(f.writer, package(2), uuid())
      restart(request, f.judge, "stale")
      assert @denied = approve.()
      assert [_] = approvals(request)
    end)
  end

  test "AC049: PostgreSQL rejects mutation, duplicate versions and mismatched retained review evidence" do
    fixture(fn f ->
      %{id: id} = create(f)
      assert {:ok, %{id: request}} = Temperament.review_candidate(f.judge, id, package(), uuid())
      original = Ash.get!(Candidate, id, authorize?: false)

      assert {:error, %Postgrex.Error{postgres: %{code: :check_violation}}} =
               Repo.query("UPDATE temperament_candidates SET version = 2 WHERE id=$1", [
                 Ecto.UUID.dump!(id)
               ])

      attrs =
        Map.take(original, [:grant_id, :grant_version, :author_id, :subject, :digest, :version])

      assert {:error, _} =
               Ash.create(Candidate, Map.put(attrs, :id, uuid()),
                 action: :submit,
                 authorize?: false
               )

      assert {:error, %Postgrex.Error{postgres: %{code: :foreign_key_violation}}} =
               Repo.query(
                 """
                 INSERT INTO temperament_candidate_reviews (id,grant_id,grant_version,digest,actor_id,author_id,scope,candidate_id)
                 SELECT gen_random_uuid(),gen_random_uuid(),grant_version,repeat('0',64),actor_id,author_id,scope,candidate_id
                 FROM temperament_candidate_reviews WHERE id=$1
                 """,
                 [Ecto.UUID.dump!(request)]
               )

      assert [review] = reviews(id)
      assert review.id == request
      assert Ash.get!(Candidate, id, authorize?: false).digest == original.digest
    end)
  end

  test "AC001/042: committed grant withdrawal wins over approval and fresh authority cannot revive the old review" do
    fixture(fn f ->
      %{id: id, digest: digest} = create(f)
      assert {:ok, %{id: request}} = Temperament.review_candidate(f.judge, id, package(), uuid())
      revoke = fn -> revoke(f.judge, f.signer) end
      approve = fn -> Temperament.approve_candidate(f.judge, request, digest) end
      assert {%{state: :revoked}, @denied} = contend(revoke, approve)
      assert [] = approvals(request)
      assert [:reviewed] = events(request)
      grant = f.judge.grant_id

      assert [obligation] =
               EvidenceObligation
               |> Ash.Query.filter(
                 grant_id == ^grant and evidence_type == :identity_grant_revoked
               )
               |> Ash.read!(authorize?: false)

      assert :materialized = NewYou.Proof.P813.materialize_after_restart(obligation.id)
      assert {:ok, :ok} = P813HoldFixture.step_up(f.reviewer, :assessment_review)
      replacement = access(f.reviewer, f.author, f.signer, :methodology)
      assert @denied = Temperament.approve_candidate(replacement, request, digest)
      assert {:ok, _} = Temperament.review_candidate(replacement, id, package(), uuid())
    end)
  end

  test "FI04: competing authorship commands cannot assign one version to two subjects" do
    fixture(fn f ->
      %{id: original} = create(f)
      next = uuid()
      losing = uuid()
      changed = put_in(package(2), ["en", "q1", "text"], "Other test")

      assert {{:ok, %{id: ^next}}, @denied} =
               contend(
                 fn -> Temperament.create_candidate(f.writer, package(2), next) end,
                 fn -> Temperament.create_candidate(f.writer, changed, losing) end
               )

      assert [^original, ^next] =
               Candidate
               |> Ash.Query.filter(author_id == ^f.author.id)
               |> Ash.Query.sort(:version)
               |> Ash.read!(authorize?: false)
               |> Enum.map(& &1.id)

      assert @denied = Temperament.review_candidate(f.judge, next, changed, uuid())
    end)
  end

  test "FI01/04: a successor and approval replay serialize on the same author" do
    fixture(fn f ->
      %{id: id, digest: digest} = create(f)
      assert {:ok, %{id: request}} = Temperament.review_candidate(f.judge, id, package(), uuid())
      approve = fn -> Temperament.approve_candidate(f.judge, request, digest) end
      assert {{:ok, receipt}, {:ok, receipt}} = contend(approve, approve)
      assert [_] = approvals(request)
      successor = fn -> Temperament.create_candidate(f.writer, package(2), uuid()) end
      assert {{:ok, _}, @denied} = contend(successor, approve)
      assert @denied = successor.()
      assert [_] = approvals(request)
      assert [:approved, :reviewed] = events(request)
    end)
  end

  test "AC001: step-up expiry while the candidate is locked prevents approval" do
    fixture(fn f ->
      %{id: id, digest: digest} = create(f)
      assert {:ok, %{id: request}} = Temperament.review_candidate(f.judge, id, package(), uuid())

      lock = fn ->
        Candidate
        |> Ash.Query.filter(id == ^id)
        |> Ash.Query.lock(:for_update)
        |> Ash.read_one!(authorize?: false)
      end

      session = Ash.get!(Session, f.judge.credentials.session_id, authorize?: false)
      deadline = DateTime.add(DateTime.utc_now(), 2)

      Ash.update!(session, %{step_up_expires_at: deadline},
        action: :set_step_up,
        authorize?: false
      )

      assert {%Candidate{}, @denied} =
               contend(
                 lock,
                 fn -> Temperament.approve_candidate(f.judge, request, digest) end,
                 fn ->
                   now = DateTime.utc_now()
                   assert DateTime.before?(now, deadline)
                   Process.sleep(DateTime.diff(deadline, now, :millisecond) + 5)
                   assert DateTime.after?(DateTime.utc_now(), deadline)
                 end
               )

      assert [] = approvals(request)
      assert [:reviewed] = events(request)
    end)
  end

  test "AC004/055 FI03: bind the exact review basis and reject cross-purpose or forged Audit evidence" do
    fixture(fn f ->
      subject = package()

      assert @denied =
               Temperament.create_candidate(f.writer, Map.delete(subject, "requirements"), uuid())

      assert @denied =
               Temperament.create_candidate(
                 f.writer,
                 Map.put(subject, "requirements", ["methodology"]),
                 uuid()
               )

      %{id: id} = create(f)

      assert {:error, _} =
               NewYou.Audit.record_candidate_event(
                 %{id: uuid(), actor_id: f.reviewer.id, grant_id: f.judge.grant_id},
                 :approved
               )

      {:ok, :ok} = P813HoldFixture.step_up(f.reviewer, :pricing)
      assert @denied = Temperament.review_candidate(f.judge, id, subject, uuid())
      assert [] = reviews(id)
    end)
  end

  test "FI01/05: author withdrawal blocks reads of earlier approval receipts even after a replacement grant" do
    fixture(fn f ->
      %{id: id, digest: digest} = create(f)
      {:ok, %{id: request}} = Temperament.review_candidate(f.judge, id, package(), uuid())
      approve = fn -> Temperament.approve_candidate(f.judge, request, digest) end

      assert {{:ok, _}, %{state: :revoked}} =
               contend(approve, fn -> revoke(f.writer, f.signer) end)

      {:ok, :ok} = P813HoldFixture.step_up(f.author, :assessment_review)
      replacement = access(f.author, f.author, f.signer, :author)
      assert @denied = approve.()
      assert @denied = Temperament.create_candidate(replacement, package(), id)
      assert {:ok, _} = Temperament.create_candidate(replacement, package(2), uuid())
      assert [_] = approvals(request)
    end)
  end

  test "AC042: neutral text stays out of Audit, query metadata, receipts and errors" do
    fixture(fn f ->
      marker = "neutral-" <> uuid()
      subject = put_in(package(), ["af", "q1", "text"], marker)
      handler = make_ref()

      :ok =
        :telemetry.attach(
          handler,
          [:new_you, :repo, :query],
          &__MODULE__.detect/4,
          {self(), marker}
        )

      try do
        log =
          ExUnit.CaptureLog.capture_log(fn ->
            assert {:ok, %{id: id, digest: digest} = row} =
                     Temperament.create_candidate(f.writer, subject, uuid())

            assert @denied = Temperament.review_candidate(f.judge, id, package(), uuid())

            assert {:ok, %{id: request} = receipt} =
                     Temperament.review_candidate(f.judge, id, subject, uuid())

            assert {:ok, ^receipt} = Temperament.approve_candidate(f.judge, request, digest)

            evidence =
              CandidateEvent
              |> Ash.Query.filter(review_id == ^request)
              |> Ash.read!(authorize?: false)

            assert length(evidence) == 2

            assert :binary.match(:erlang.term_to_binary({row, receipt, evidence}), marker) ==
                     :nomatch
          end)

        refute log =~ marker
        refute_received :candidate_leak
        Repo.query!("SELECT $1::text", [marker], log: false)
        assert_received :candidate_leak
      after
        :telemetry.detach(handler)
      end
    end)
  end

  def detect(_, _, meta, {pid, marker}) do
    if self() == pid and :binary.match(:erlang.term_to_binary(meta), marker) != :nomatch,
      do: send(pid, :candidate_leak)
  end

  defp fixture(fun) do
    P805.with_credential_fixture(fn ->
      author = P813HoldFixture.factor_member()
      reviewer = P813HoldFixture.factor_member()
      signer = P813HoldFixture.member()
      assert {:ok, :ok} = P813HoldFixture.step_up(author, :assessment_review)
      assert {:ok, :ok} = P813HoldFixture.step_up(reviewer, :assessment_review)

      fun.(%{
        author: author,
        reviewer: reviewer,
        signer: signer,
        writer: access(author, author, signer, :author),
        judge: access(reviewer, author, signer, :methodology)
      })
    end)
  end

  defp create(f) do
    {:ok, row} = Temperament.create_candidate(f.writer, package(), uuid())
    row
  end

  defp revoke(actor, signer) do
    IdentityGrant
    |> Ash.get!(actor.grant_id, authorize?: false)
    |> Ash.update!(%{actor_id: signer.id, reason_code: :security_review},
      action: :revoke,
      authorize?: false
    )
  end

  defp reviews(id),
    do: CandidateReview |> Ash.Query.filter(candidate_id == ^id) |> Ash.read!(authorize?: false)

  defp approvals(id),
    do: CandidateApproval |> Ash.Query.filter(review_id == ^id) |> Ash.read!(authorize?: false)

  defp events(id),
    do:
      CandidateEvent
      |> Ash.Query.filter(review_id == ^id)
      |> Ash.read!(authorize?: false)
      |> Enum.map(& &1.stage)
      |> Enum.sort()

  defp uuid, do: Ecto.UUID.generate()

  defp restart(request, access, expected) do
    # Only the synthetic child receives this ephemeral signing key, through stdin.
    payload =
      Jason.encode!(%{
        request: request,
        access: access,
        expected: expected,
        signing_secret:
          Base.encode64(Application.fetch_env!(:new_you, :identity_token_signing_secret))
      })

    {program, args} =
      NewYou.Proof.FreshMix.command([
        "run",
        "--no-compile",
        "test/proof/well328_candidate_restart.exs"
      ])

    assert %{status: :ok, cleanup: :confirmed, marker: :s1_completed} =
             NewYou.Proof.P815Port.run(program, args, payload, 60_000)
  end
end
