defmodule NewYou.Temperament.PublicationsTest do
  use ExUnit.Case, async: false
  alias NewYou.Temperament
  alias NewYou.Proof.P805
  alias NewYou.Identity.{IdentityGrant, Session}
  import NewYou.CandidateFixtures
  import NewYou.Proof.DeclarationFixtures
  require Ash.Query
  @denied {:error, :unavailable}

  test "AC005/018/034/001 approval alone is inert, publication binds every decision and both locales" do
    fixture(fn f ->
      c = approved(f, package())
      assert @denied = resolve(f)
      assert @denied = Temperament.publish_candidate(f.methodology, c)
      assert @denied = publish(f, %{c | digest: String.duplicate("0", 64)})
      assert @denied = publish(f, %{c | reviews: Map.delete(c.reviews, "af")})
      assert @denied = publish(f, put_in(c.reviews["af"], c.reviews["en"]))
      assert {:ok, ^c} = publish(f, c)

      for locale <- ~w(en af) do
        assert {:ok, %{binding: ^c, locale: ^locale}} = resolve(f, locale)
      end

      assert @denied = resolve(f, "de")
    end)
  end

  test "AC063 a committed editorial review needs its own approval and a separate publisher" do
    fixture(fn f ->
      c = approved(f, package(), :editorial)
      assert @denied = publish(f, c)

      assert {:ok, _} =
               NewYou.Content.AssessmentReview.approve(
                 f.editorial,
                 :editorial,
                 c.reviews["editorial"],
                 c.digest
               )

      judge_publisher = access(f.reviewer, f.author, f.signer, :publish)
      assert @denied = Temperament.publish_candidate(judge_publisher, c)
      assert @denied = Temperament.publish_candidate(%{f.publisher | author_id: f.reviewer.id}, c)
      assert [] = stages(c)
      assert {:ok, ^c} = publish(f, c)
    end)
  end

  test "AC006/076 ordinary retirement preserves pins and never falls back after a successor" do
    fixture(fn f ->
      c = approved(f, package())
      assert {:ok, ^c} = publish(f, c)
      next = approved(f, package(2))
      assert {:ok, %{binding: ^c}} = resolve(f)

      assert {{:ok, %{binding: ^c}}, {:ok, :retired}} =
               contend(fn -> resolve(f) end, fn -> retire(f, c) end)

      assert @denied = publish(f, c)
      assert @denied = resolve(f)
      assert {:ok, ^next} = publish(f, next)
      assert {:ok, :withdrawn} = withdraw(f, c)
      assert {:ok, %{binding: ^next}} = resolve(f)
      assert {{:ok, :retired}, @denied} = contend(fn -> retire(f, next) end, fn -> resolve(f) end)
      assert {:ok, :retired} = retire(f, next)
      assert @denied = resolve(f)
    end)
  end

  test "AC033/081 duplicate publication converges and withdrawal defeats stale replay" do
    fixture(fn f ->
      c = approved(f, package())
      run = fn -> publish(f, c) end
      assert {{:ok, ^c}, {:ok, ^c}} = contend(run, run)
      assert {{:ok, :withdrawn}, @denied} = contend(fn -> withdraw(f, c) end, run)
      assert @denied = resolve(f)
      assert {:ok, :withdrawn} = withdraw(f, c)
      assert @denied = retire(f, c)
    end)
  end

  test "AC005 revocation, successor and publication serialize in both orders" do
    for first <- [true, false], other <- [:revocation, :successor] do
      fixture(fn f ->
        c = approved(f, package())
        run = fn -> publish(f, c) end

        change = fn ->
          case other do
            :revocation -> revoke(f.af, f.signer)
            :successor -> {:ok, _} = Temperament.create_candidate(f.writer, package(2), uuid())
          end

          :changed
        end

        if first do
          assert {{:ok, ^c}, :changed} = contend(run, change)
          if other == :revocation, do: assert(@denied = resolve(f))
        else
          assert {:changed, @denied} = contend(change, run)
          assert @denied = resolve(f)
        end
      end)
    end
  end

  test "AC004/055 source and publisher grants stay binding after publication" do
    for scope <- [:writer, :publisher, :methodology] do
      fixture(fn f ->
        c = approved(f, package())
        assert {:ok, ^c} = publish(f, c)
        revoke(Map.fetch!(f, scope), f.signer)
        assert @denied = resolve(f)
        assert @denied = publish(f, c)
        assert [:published] = stages(c)
        if scope != :publisher, do: assert({:ok, :withdrawn} = withdraw(f, c))
      end)
    end
  end

  test "AC081/006 recover committed publication and retirement from a new BEAM after lost ACK" do
    fixture(fn f ->
      c = approved(f, package())

      for {command, expected} <- [
            {&publish/2, "active"},
            {&retire/2, "retired"},
            {&withdraw/2, "withdrawn"}
          ] do
        task =
          P805.independent_fixture_task(fn ->
            {:ok, _} = command.(f, c)
            :ack_lost
          end)

        assert :ack_lost = Task.await(task)
        restart(f, c, expected)
      end

      assert [:published, :retired, :withdrawn] = stages(c)
    end)
  end

  defp restart(f, c, expected) do
    payload =
      Jason.encode!(%{
        binding: c,
        access: f.publisher,
        expected: expected,
        signing_secret:
          Base.encode64(Application.fetch_env!(:new_you, :identity_token_signing_secret))
      })

    {program, args} =
      NewYou.Proof.FreshMix.command(["run", "--no-compile", "test/proof/well330_restart.exs"])

    assert %{status: :ok, cleanup: :confirmed, marker: :s1_completed} =
             NewYou.Proof.P815Port.run(program, args, payload, 60_000)
  end

  test "AC063 fully reviewed arbitrary specialist text is outside the neutral source" do
    fixture(fn f ->
      for {text, n} <- Enum.with_index(["Health advice", "Faith guidance"], 1) do
        c = approved(f, put_in(package(n), ["en", "q1", "text"], text))
        assert @denied = publish(f, c)
        assert @denied = resolve(f)
      end
    end)
  end

  test "AC042 E1 failure prevents publication and an owner write failure rolls back the whole transition" do
    fixture(fn f ->
      c = approved(f, package())

      for table <-
            ~w(audit_assessment_publications content_assessment_publications temperament_assessment_publications) do
        P805.with_rejected_insert(table, fn reached ->
          assert @denied = publish(f, c)
          assert reached.()
        end)

        assert [] = stages(c)
        assert @denied = resolve(f)
      end

      assert {:ok, ^c} = publish(f, c)

      P805.with_rejected_insert("audit_assessment_publications", fn reached ->
        assert @denied = withdraw(f, c)
        assert reached.()
      end)

      assert [:published] = stages(c)
      assert {:ok, %{binding: ^c}} = resolve(f)

      P805.with_rejected_insert("evidence_obligations", fn reached ->
        assert {:ok, :withdrawn} = withdraw(f, c)
        refute reached.()
      end)

      assert [:published, :withdrawn] = stages(c)
      assert @denied = resolve(f)
    end)
  end

  test "AC033 withdrawal and eligibility order both ways without stale access" do
    for first <- [true, false] do
      fixture(fn f ->
        c = approved(f, package())
        assert {:ok, ^c} = publish(f, c)
        read = fn -> resolve(f) end
        stop = fn -> withdraw(f, c) end

        if first do
          assert {{:ok, %{binding: ^c}}, {:ok, :withdrawn}} = contend(read, stop)
        else
          assert {{:ok, :withdrawn}, @denied} = contend(stop, read)
        end

        assert @denied = resolve(f)
      end)
    end
  end

  test "AC001 publisher assurance expires during the candidate lock wait" do
    fixture(fn f ->
      c = approved(f, package())
      session = Ash.get!(Session, f.publisher.credentials.session_id, authorize?: false)
      deadline = DateTime.add(DateTime.utc_now(), 2)

      Ash.update!(session, %{step_up_expires_at: deadline},
        action: :set_step_up,
        authorize?: false
      )

      lock = fn -> Ash.get!(Temperament.Candidate, c.id, authorize?: false, lock: :for_update) end

      assert {%Temperament.Candidate{}, @denied} =
               contend(lock, fn -> publish(f, c) end, fn ->
                 now = DateTime.utc_now()
                 assert DateTime.before?(now, deadline)
                 Process.sleep(DateTime.diff(deadline, now, :millisecond) + 5)
               end)

      assert [] = stages(c)
    end)
  end

  defp stages(c) do
    results =
      for resource <- [
            NewYou.Audit.AssessmentPublication,
            NewYou.Content.AssessmentPublication,
            Temperament.AssessmentPublication
          ] do
        resource
        |> Ash.Query.filter(candidate_id == ^c.id)
        |> Ash.read!(authorize?: false)
        |> Enum.map(fn event ->
          assert event.digest == c.digest and event.reviews == c.reviews
          event.stage
        end)
        |> Enum.sort()
      end

    assert [stages] = Enum.uniq(results)
    stages
  end

  defp fixture(fun) do
    P805.with_credential_fixture(fn -> fun.(with_publisher(parties())) end)
  end

  defp revoke(actor, signer) do
    IdentityGrant
    |> Ash.get!(actor.grant_id, authorize?: false)
    |> Ash.update!(%{actor_id: signer.id, reason_code: :security_review},
      action: :revoke,
      authorize?: false
    )
  end

  defp publish(f, c), do: Temperament.publish_candidate(f.publisher, c)
  defp retire(f, c), do: Temperament.retire_candidate(f.publisher, c)
  defp withdraw(f, c), do: Temperament.withdraw_candidate(f.publisher, c)
  defp resolve(f, locale \\ "en"), do: Temperament.eligible_version(f.author.id, locale)
  defp uuid, do: Ecto.UUID.generate()
end
