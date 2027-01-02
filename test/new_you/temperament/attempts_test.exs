defmodule NewYou.Temperament.AttemptsTest do
  use ExUnit.Case, async: false
  alias NewYou.{Temperament, Privacy.SyntheticSuppression}
  alias NewYou.Commerce.PaidFixtureBundle
  alias NewYou.Proof.P805
  import NewYou.CandidateFixtures
  import NewYou.Proof.DeclarationFixtures
  import NewYou.Commerce.OfferFixtures, only: [proof: 1, set_delivery: 3]

  test "AC003/008/019/034 one exact admission keeps the original unused right on lost acknowledgement" do
    fixture(fn p, request, _f ->
      before = rights(p)

      assert {:ok, %{state: :active} = attempt} =
               Temperament.start_attempt(p.credentials, request)

      assert {:ok, ^attempt} = Temperament.start_attempt(p.credentials, request)
      assert DateTime.diff(attempt.deadline, attempt.started_at) == 720 * 3600
      assert attempt.binding == request.binding
      assert rights(p) == before
    end)
  end

  @denied {:error, :unavailable}
  alias NewYou.Temperament.{Attempt, AssessmentDeliveryEvidence}
  alias NewYou.Communications
  alias NewYou.Communications.AssessmentReminder
  defp receipt(id), do: Ash.get!(AssessmentReminder, id, authorize?: false, error?: false)

  alias NewYou.Entitlements.PlanRight

  defp edit(a, revision, change) do
    %{binding: a.binding, locale: a.locale, revision: revision, change: change}
  end

  defp credit(p), do: Enum.find(rows(PlanRight, p), &(&1.component == :assessment))

  test "MG-341-01 only the edit that advanced the revision can be acknowledged" do
    fixture(fn p, r, _ ->
      assert {:ok, a} = Temperament.start_attempt(p.credentials, r)

      save = fn n, change ->
        Temperament.save_progress(p.credentials, a.id, edit(a, n, change))
      end

      answer = %{"q1" => "o1"}
      feedback = {:feedback, true}
      assert {:ok, %{revision: 1}} = save.(0, answer)
      held = credit(p)
      assert [%{started_scoring_at: at}] = rows(Attempt, p)
      assert {:ok, %{revision: 2} = second} = save.(1, feedback)
      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} = restart(p, a, "mixed")
      assert @denied = save.(1, answer)
      assert @denied = save.(1, {:feedback, false})
      assert {:ok, ^second} = save.(1, feedback)
      assert {:ok, %{revision: 3} = third} = save.(2, answer)
      assert @denied = save.(2, feedback)
      assert {:ok, ^third} = save.(2, answer)
      assert [%{started_scoring_at: ^at, revision: 3}] = rows(Attempt, p)
      assert held == credit(p)
    end)
  end

  test "WELL-341 AC010/012/044/066/074 exact editable progress and one original claim" do
    fixture(fn p, r, f ->
      x = credit(p)
      assert {:ok, a} = Temperament.start_attempt(p.credentials, r)
      save = fn input -> Temperament.save_progress(p.credentials, a.id, input) end
      initial = edit(a, 0, %{"q1" => "o1"})
      assert @denied = Temperament.save_progress(f.payer.credentials, a.id, initial)

      for bad <- [
            %{},
            %{"q1" => "unknown"},
            %{"other" => "o1"},
            %{"q1" => nil},
            %{"q1" => "o1", "other" => "o2"}
          ] do
        assert @denied = save.(edit(a, 0, bad))
      end

      assert @denied = save.(%{initial | locale: "af"})
      assert @denied = save.(%{initial | binding: %{a.binding | version: 0}})

      assert {:ok, %{revision: 1, answers: %{}, feedback: true}} =
               save.(edit(a, 0, {:feedback, true}))

      assert x == credit(p)
      assert [%{started_scoring_at: nil}] = rows(Attempt, p)
      input = edit(a, 1, %{"q1" => "o1"})
      assert {:ok, %{revision: 2} = saved} = save.(input)
      assert {:ok, ^saved} = save.(input)
      assert [%{started_scoring_at: at, claim_id: cycle}] = rows(Attempt, p)
      assert at && cycle
      assert credit(p) == %{x | claim_id: cycle}
      assert {:ok, :retired} = Temperament.retire_candidate(f.publisher, r.binding)

      assert {:ok, %{revision: 3, answers: %{"q1" => "o2"}} = edited} =
               save.(edit(a, 2, %{"q1" => "o2"}))

      assert @denied = save.(input)
      assert @denied = save.(edit(a, 3, %{"q1" => "bad"}))
      assert {:ok, ^edited} = Temperament.resume_attempt(p.credentials, a.id)
      assert [%{started_scoring_at: ^at, claim_id: ^cycle}] = rows(Attempt, p)
      assert {:ok, :withdrawn} = Temperament.withdraw_candidate(f.publisher, r.binding)
      assert @denied = Temperament.resume_attempt(p.credentials, a.id)
    end)
  end

  test "WELL-341 AC034/074 foreign and missing resumes have the same denial" do
    fixture(fn p, r, f ->
      assert {:ok, a} = Temperament.start_attempt(p.credentials, r)
      answers = %{"q1" => "o1"}

      assert {:ok, %{revision: 1, answers: ^answers} = saved} =
               Temperament.save_progress(p.credentials, a.id, edit(a, 0, answers))

      before = rows(Attempt, p)
      held = credit(p)
      other = f.payer.credentials
      assert @denied = Temperament.resume_attempt(other, Ecto.UUID.generate())
      assert @denied = Temperament.resume_attempt(other, a.id)
      assert {:ok, ^saved} = Temperament.resume_attempt(p.credentials, a.id)
      assert rows(Attempt, p) == before
      assert credit(p) == held
    end)
  end

  alias NewYou.{Commerce, Entitlements}
  alias NewYou.Proof.P813HoldFixture
  alias NewYou.Identity.CommercialGrantFixture, as: Grants

  test "MG-341-03 rejected second owner updates roll back claim and release" do
    fixture(fn p, r, _ ->
      x = credit(p)
      assert {:ok, a} = Temperament.start_attempt(p.credentials, r)

      assert {:ok, _} =
               Temperament.save_progress(p.credentials, a.id, edit(a, 0, {:feedback, true}))

      save = fn -> Temperament.save_progress(p.credentials, a.id, edit(a, 1, %{"q1" => "o1"})) end
      reject_update(p, :claim, save)
      assert {:ok, %{revision: 2, feedback: true} = saved} = save.()
      assert {:ok, ^saved} = save.()
      assert [%{claim_id: cycle, started_scoring_at: at}] = rows(Attempt, p)
      assert at && cycle && credit(p) == %{x | claim_id: cycle}
      Process.put({Temperament.Attempts, :clock}, a.deadline)
      expire = fn -> Temperament.Attempts.expire(a.id) end
      reject_update(p, :release, expire)
      assert {:ok, :expired} = expire.()
      assert {:ok, :expired} = expire.()
      assert credit(p) == x

      assert [%{state: :expired, revision: 2, started_scoring_at: ^at, claim_id: ^cycle}] =
               rows(Attempt, p)
    end)
  end

  defp reject_update(p, operation, run) do
    before = rows(Attempt, p)
    x = credit(p)

    P805.with_rejected_attempt_update(operation, fn reached? ->
      assert @denied = run.()
      assert reached?.()
    end)

    assert rows(Attempt, p) == before
    assert credit(p) == x
  end

  test "MG-341-03 unresolved monetary outcome fences progress without ending X" do
    P813HoldFixture.with_fixture(fn _ ->
      paid_attempt(3600, fn p, r, %{paid: paid} ->
        assert {:ok, a} = Temperament.start_attempt(p.credentials, r)
        before = rows(Attempt, p)
        x = credit(p)
        credentials = paid.payer.credentials

        authorization =
          proof(%{
            scope: :hosted_refund_authorization,
            purchase_id: r.purchase_id,
            quote_id: paid.accepted.terms.quote_id,
            payment_id: paid.payment.id,
            transaction_id: paid.payment.fixture_transaction_id,
            payer_id: paid.payer.account_id,
            recipient_id: p.account_id,
            amount_minor:
              Commerce.OfferAdmission.accepted_component_minor(paid.accepted.terms, :assessment),
            currency: "ZAR",
            allocation: :assessment
          })

        assert {:ok, refund} = Commerce.authorize_fixture_refund(credentials, authorization)
        assert {:ok, _} = Commerce.reserve_fixture_refund(credentials, refund.id)

        assert {:ok, %{state: :unresolved}} =
                 Commerce.dispatch_fixture_refund(credentials, refund.id)

        assert {:ok, %{status: :unresolved}} =
                 Commerce.FixtureRefunds.payment_correction(paid.payment.id)

        assert @denied =
                 Temperament.save_progress(p.credentials, a.id, edit(a, 0, %{"q1" => "o1"}))

        assert @denied = Temperament.resume_attempt(p.credentials, a.id)
        assert rows(Attempt, p) == before
        assert credit(p) == x
      end)
    end)
  end

  test "MG450-02 an outstanding commercial correction prevents Home Start on a held right" do
    P813HoldFixture.with_fixture(fn finance ->
      paid_attempt(3600, fn p, r, f ->
        key = :synthetic_participant_assessment_publisher
        previous = Application.fetch_env(:new_you, key)
        Application.put_env(:new_you, key, r.author_id)

        try do
          assert {:ok, %{state: :start}} =
                   Temperament.participant_assessment(p.credentials, "en", :home)

          assert {:ok, _} = approved_refund(finance, f.paid).()
          assert %{state: :held_unconsumed, claim_id: nil} = credit(p)

          assert {:ok, %{state: :unavailable}} =
                   Temperament.participant_assessment(p.credentials, "en", :home)

          assert @denied = Temperament.start_attempt(p.credentials, r)
          assert [] = rows(Attempt, p)
          assert is_nil(credit(p).claim_id)
        after
          case previous do
            {:ok, value} -> Application.put_env(:new_you, key, value)
            :error -> Application.delete_env(:new_you, key)
          end
        end
      end)
    end)
  end

  for winner <- [:save, :refund, :rollback, :lost_ack, :refund_rollback] do
    @winner winner
    test "WELL-341 RACE-01 AC011/029 DEC-331 #{@winner} at the Commerce obligation" do
      P813HoldFixture.with_fixture(fn finance ->
        paid_attempt(3600, fn p, r, f ->
          paid = f.paid
          apply_refund = approved_refund(finance, paid)
          assert {:ok, a} = Temperament.start_attempt(p.credentials, r)

          save = fn ->
            Temperament.save_progress(p.credentials, a.id, edit(a, 0, %{"q1" => "o1"}))
          end

          plan = Enum.find(rows(PlanRight, p), &(&1.component == :plan))
          x = credit(p)
          race_refund(@winner, save, apply_refund, p, x)
          assert @denied = save.()
          assert @denied = Temperament.resume_attempt(p.credentials, a.id)
          require Ash.Query

          assert [refund] =
                   Commerce.FixtureRefund
                   |> Ash.Query.filter(payment_id == ^paid.payment.id)
                   |> Ash.read!(authorize?: false)

          assert refund.state == :owed and refund.allocation == :assessment
          assert refund.payment_id == paid.payment.id
          assert :ok = PaidFixtureBundle.settle!(paid, refund)
          assert credit(p).state == :ended
          shift(a, 721)
          assert {:ok, :expired} = Temperament.Attempts.expire(a.id)
          assert credit(p).id == x.id and credit(p).state == :ended
          assert plan in rows(PlanRight, p)

          assert @denied =
                   Temperament.start_attempt(p.credentials, %{
                     r
                     | operation_id: Ecto.UUID.generate()
                   })
        end)
      end)
    end
  end

  defp race_refund(order, save, apply_refund, p, x) do
    case order do
      :refund_rollback ->
        failed = fn -> reject_refund_evidence(apply_refund) end

        assert {{:error, :commercial_correction_unavailable}, {:ok, %{revision: 1}}} =
                 contend_at_commit(refund_holder(:refund, failed), save)

        require Ash.Query

        assert [] =
                 Commerce.FixtureRefund
                 |> Ash.Query.filter(payment_id == ^x.payment_id)
                 |> Ash.read!(authorize?: false)

        assert credit(p).claim_id
        assert {:ok, _} = apply_refund.()

      :save ->
        assert {{:ok, _}, {:ok, _}} = contend(save, apply_refund)
        assert credit(p).claim_id

      :rollback ->
        assert {{:error, _}, {:ok, _}} =
                 contend_at_commit(
                   rollback_holder(save),
                   apply_refund
                 )

        assert x == credit(p)

      order ->
        first = refund_holder(order, apply_refund)
        assert {result, @denied} = contend_at_commit(first, save)
        assert result == :lost or match?({:ok, _}, result)
        assert x == credit(p)
    end
  end

  defp reject_refund_evidence(apply_refund) do
    P805.with_rejected_insert("evidence_obligations", fn reached? ->
      result = apply_refund.()
      assert reached?.()
      result
    end)
  end

  defp rollback_holder(save) do
    fn barrier ->
      Ash.transact(Attempt, fn ->
        assert {:ok, _} = save.()
        barrier.()
        Ash.DataLayer.rollback(Attempt, :abort)
      end)
    end
  end

  defp refund_holder(order, apply_refund) do
    fn barrier ->
      event = [:new_you, :commerce, :fixture_commercial_decision, :checkpoint]
      key = make_ref()
      :ok = :telemetry.attach(key, event, &__MODULE__.obligation/4, barrier)

      try do
        if order == :lost_ack do
          Process.put({Commerce.FixtureCommercialDecisions, :answer_fault}, :after_commit)
          assert_raise RuntimeError, "fixture owner answer fault", apply_refund
          :lost
        else
          apply_refund.()
        end
      after
        :telemetry.detach(key)
      end
    end
  end

  def obligation(_, _, %{stage: :obligation_written}, barrier), do: barrier.()

  defp approved_refund(f, paid) do
    id = paid.accepted.purchase_id
    payer = paid.payer.account_id
    issuer = P813HoldFixture.factor_member()
    approval = Grants.approve(id, payer, issuer, f.approver, :approve_finance_commercial_grant)
    Grants.step_up!(issuer)
    propose = Grants.issue!(issuer, approval, f.actor, :finance_correct_propose)
    check = Grants.issue!(issuer, approval, f.reviewer, :finance_correct_approve)
    apply = Grants.issue!(issuer, approval, f.actor, :finance_correct_apply)
    maker = Grants.step_up!(f.actor)
    checker = Grants.step_up!(f.reviewer)
    :ok = NewYou.Privacy.allow_fixture_commercial_case(payer, id)

    assert {:ok, %{id: decision}} =
             Commerce.propose_fixture_commercial_correction(maker, propose.id, %{
               purchase_id: id,
               payment_id: paid.payment.id,
               allocation: :assessment,
               amount_minor:
                 Commerce.OfferAdmission.accepted_component_minor(
                   paid.accepted.terms,
                   :assessment
                 ),
               reason: :unused_component
             })

    assert {:ok, %{state: :approved}} =
             Commerce.review_fixture_commercial_correction(checker, check.id, decision, :approve)

    fn -> Commerce.apply_fixture_commercial_correction(maker, apply.id, decision) end
  end

  test "WELL-341 RACE-02/03/04 concurrent edits, exact deadline, reclaim and stale A" do
    fixture(fn p, r, _ ->
      x = credit(p)
      assert {:ok, a} = Temperament.start_attempt(p.credentials, r)

      save = fn option ->
        Temperament.save_progress(p.credentials, a.id, edit(a, 0, %{"q1" => option}))
      end

      assert {{:ok, saved}, @denied} = contend(fn -> save.("o1") end, fn -> save.("o2") end)
      assert {:ok, ^saved} = save.("o1")
      first = credit(p).claim_id
      assert first

      assert {:ok, %{assessment: :held_unconsumed}} =
               Entitlements.fixture_purchase_rights(p.credentials, r.purchase_id)

      clock = fn offset ->
        Process.put(
          {Temperament.Attempts, :clock},
          DateTime.add(a.deadline, offset, :microsecond)
        )
      end

      expire = fn ->
        clock.(0)
        Temperament.Attempts.expire(a.id)
      end

      late = fn ->
        clock.(1)
        save.("o2")
      end

      timely = fn ->
        clock.(-1)
        Temperament.save_progress(p.credentials, a.id, edit(a, 1, %{"q1" => "o3"}))
      end

      assert {{:ok, %{deadline: deadline}}, {:ok, :expired}} = contend(timely, expire)
      assert deadline == a.deadline
      assert {{:ok, :expired}, @denied} = contend(expire, late)
      assert credit(p) == x

      assert {:ok, %{assessment: :available_unused}} =
               Entitlements.fixture_purchase_rights(p.credentials, r.purchase_id)

      assert {:ok, b} =
               Temperament.start_attempt(p.credentials, %{r | operation_id: Ecto.UUID.generate()})

      claim_b = fn ->
        Temperament.save_progress(p.credentials, b.id, edit(b, 0, %{"q1" => "o2"}))
      end

      assert {{:ok, _}, {:ok, :expired}} = contend(claim_b, expire)
      second = credit(p).claim_id
      assert second && second != first
      assert {{:ok, :expired}, {:ok, _}} = contend(expire, claim_b)

      assert {:error, _} =
               Ash.transact(PlanRight, fn -> Entitlements.release_assessment(x.id, first) end)

      for attempt <- [a, b] do
        stale =
          proof(%{scope: :assessment_technical_failure, attempt_id: attempt.id, claim_id: first})

        assert @denied = Temperament.preserve_attempt(stale)
      end

      assert credit(p) == %{x | claim_id: second}
      assert @denied = Temperament.resume_attempt(p.credentials, a.id)
      assert {:ok, %{answers: %{"q1" => "o2"}}} = Temperament.resume_attempt(p.credentials, b.id)
    end)
  end

  test "WELL-341 AC022/023 expiry rolls back coherently and wins at the exact deadline" do
    fixture(fn p, r, _ ->
      x = credit(p)
      assert {:ok, a} = Temperament.start_attempt(p.credentials, r)

      save = fn revision, option ->
        Temperament.save_progress(p.credentials, a.id, edit(a, revision, %{"q1" => option}))
      end

      assert {{:ok, _}, @denied} = contend(fn -> save.(0, "o2") end, fn -> save.(0, "o1") end)
      held = credit(p)

      expire = fn ->
        Process.put({Temperament.Attempts, :clock}, a.deadline)
        Temperament.Attempts.expire(a.id)
      end

      assert {:error, _} =
               Ash.transact(Attempt, fn ->
                 assert {:ok, :expired} = expire.()
                 assert credit(p) == x
                 Ash.DataLayer.rollback(Attempt, :abort)
               end)

      assert held == credit(p)
      assert [%{state: :active}] = rows(Attempt, p)

      for offset <- [0, 1] do
        Process.put(
          {Temperament.Attempts, :clock},
          DateTime.add(a.deadline, offset, :microsecond)
        )

        assert @denied = save.(1, "o1")
        assert @denied = Temperament.resume_attempt(p.credentials, a.id)
      end

      assert {{:ok, :expired}, @denied} = contend(expire, fn -> save.(1, "o1") end)
      assert credit(p) == x
      assert [%{state: :expired, revision: 1, answers: %{"q1" => "o2"}}] = rows(Attempt, p)
    end)
  end

  test "WELL-341 AC061 verified technical failure preserves work and obligation across expiry" do
    fixture(fn p, r, _ ->
      assert {:ok, a} = Temperament.start_attempt(p.credentials, r)

      assert {:ok, _} =
               Temperament.save_progress(p.credentials, a.id, edit(a, 0, %{"q1" => "o1"}))

      held = credit(p)
      assert @denied = Temperament.preserve_attempt(%{attempt_id: a.id})

      evidence =
        proof(%{scope: :assessment_technical_failure, attempt_id: a.id, claim_id: held.claim_id})

      wrong =
        proof(%{
          scope: :assessment_technical_failure,
          attempt_id: a.id,
          claim_id: Ecto.UUID.generate()
        })

      assert @denied = Temperament.preserve_attempt(wrong)
      assert {:ok, %{state: :recovery_required}} = Temperament.preserve_attempt(evidence)
      assert {:ok, %{state: :recovery_required}} = Temperament.preserve_attempt(evidence)
      assert {:ok, [{_, @denied}]} = Communications.run_assessment_reminders(nil)
      assert [%{deadline: deadline, recovery_required: true}] = rows(Attempt, p)
      assert deadline == a.deadline
      shift(a, 721)
      assert @denied = Temperament.Attempts.expire(a.id)
      assert @denied = Temperament.resume_attempt(p.credentials, a.id)

      assert @denied =
               Temperament.start_attempt(p.credentials, %{r | operation_id: Ecto.UUID.generate()})

      assert credit(p) == held
      assert [%{answers: %{"q1" => "o1"}, recovery_required: true}] = rows(Attempt, p)
    end)
  end

  test "WELL-341 AC047/084 bounded simultaneous retries, conflicts and oversized input" do
    fixture(fn p, r, _ ->
      assert {:ok, a} = Temperament.start_attempt(p.credentials, r)
      oversized = String.duplicate("x", 8192)

      {elapsed, results} =
        :timer.tc(fn ->
          ["o1", "o2", "o1", "o2", oversized, oversized]
          |> Enum.map(fn value ->
            P805.independent_fixture_task(fn ->
              Temperament.save_progress(p.credentials, a.id, edit(a, 0, %{"q1" => value}))
            end)
          end)
          |> Task.await_many(15_000)
        end)

      assert Enum.count(results, &match?({:ok, _}, &1)) == 2
      assert Enum.count(results, &(&1 == @denied)) == 4
      assert [%{revision: 1, claim_id: cycle}] = rows(Attempt, p)
      assert cycle && credit(p).claim_id == cycle
      IO.puts("WELL-341 synthetic save batch: 6 calls, 1 revision, 4 denied, #{elapsed} us")
    end)
  end

  defp restart(p, a, cut) do
    {program, args} =
      NewYou.Proof.FreshMix.command(["run", "--no-compile", "test/proof/well341_restart.exs"])

    payload =
      Jason.encode!(%{
        id: a.id,
        cut: cut,
        credentials: p.credentials,
        fixture_key:
          Base.encode64(Application.fetch_env!(:new_you, :identity_token_signing_secret))
      })

    NewYou.Proof.P815Port.run(program, args, payload, 60_000)
  end

  @tag timeout: 180_000
  test "WELL-341 RACE-05 AC046 actual BEAM loss around save and release" do
    fixture(fn p, r, _ ->
      x = credit(p)
      assert {:ok, a} = Temperament.start_attempt(p.credentials, r)

      child = fn cut -> restart(p, a, cut) end
      assert %{status: :interrupted, cleanup: :confirmed} = child.("before")
      assert x == credit(p)
      assert [%{revision: 0, claim_id: nil}] = rows(Attempt, p)
      assert %{status: :interrupted, cleanup: :confirmed} = child.("after")
      held = credit(p)
      assert held.claim_id
      suspended = Ash.update!(held, %{}, action: :suspend_component, authorize?: false)
      assert @denied = Temperament.save_progress(p.credentials, a.id, edit(a, 0, %{"q1" => "o1"}))
      assert @denied = Temperament.resume_attempt(p.credentials, a.id)
      Ash.update!(suspended, %{}, action: :restore_component, authorize?: false)
      assert held == credit(p)
      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} = child.("retry")
      assert held == credit(p)

      assert {:ok, %{revision: 1, answers: %{"q1" => "o1"}}} =
               Temperament.resume_attempt(p.credentials, a.id)

      shift(a, 721)
      assert %{status: :interrupted, cleanup: :confirmed} = child.("release")
      assert credit(p) == x
      assert {:ok, :expired} = Temperament.Attempts.expire(a.id)
      assert credit(p) == x
    end)
  end

  for order <- [:first, :second, :rollback] do
    @order order
    test "RACE-01 AC008 two starts #{order}" do
      fixture(fn p, r, _ ->
        other = %{r | operation_id: Ecto.UUID.generate()}
        {a, b} = if @order == :second, do: {other, r}, else: {r, other}
        before = rights(p)
        left = fn -> Temperament.start_attempt(p.credentials, a) end
        account = Ash.get!(NewYou.Identity.Account, p.account_id, authorize?: false)
        assert {:ok, second} = NewYou.Identity.PasswordSession.issue_current(account)
        assert second.session_id != p.credentials.session_id
        right = fn -> Temperament.start_attempt(second, b) end

        if @order == :rollback do
          result =
            contend_at_commit(
              fn barrier ->
                Ash.transact(Attempt, fn ->
                  assert {:ok, _} = left.()
                  barrier.()
                  Ash.DataLayer.rollback(Attempt, :abort)
                end)
              end,
              right
            )

          assert {{:error, _}, {:ok, winner}} = result
          assert [%{operation_id: op, id: id}] = rows(Attempt, p)
          assert op == b.operation_id and id == winner.id
        else
          assert {{:ok, attempt}, @denied} = contend(left, right)
          assert {:ok, ^attempt} = left.()
        end

        assert [only] = rows(Attempt, p)
        assert is_nil(receipt(only.id))
        assert before == rights(p)
      end)
    end
  end

  for winner <- [:start, :retire, :history, :before_history] do
    @winner winner
    test "RACE-02/03 AC006/027 #{@winner}" do
      fixture(fn p, r, f ->
        start = fn -> Temperament.start_attempt(p.credentials, r) end
        retire = fn -> Temperament.retire_candidate(f.publisher, r.binding) end
        prior = Ash.get!(AssessmentDeliveryEvidence, p.account_id, authorize?: false)

        history = fn ->
          set_delivery(p, :successful, %{
            prior_evidence_id: prior.evidence_id,
            successful_at: DateTime.add(DateTime.utc_now(), -1)
          })
        end

        case @winner do
          :start ->
            assert {{:ok, attempt}, {:ok, :retired}} = contend(start, retire)
            assert {:ok, ^attempt} = Temperament.attempt_status(p.credentials, attempt.id)
            assert {:ok, :withdrawn} = Temperament.withdraw_candidate(f.publisher, r.binding)
            assert @denied = Temperament.attempt_status(p.credentials, attempt.id)

          :retire ->
            assert {{:ok, :retired}, @denied} = contend(retire, start)

          :history ->
            assert {{:ok, _}, @denied} = contend(history, start)

          :before_history ->
            assert {{:ok, _}, {:ok, _}} = contend(start, history)
            assert @denied = start.()
        end
      end)
    end
  end

  test "AC041/069/023 effective expiry and current inbox across lost ACK" do
    fixture(fn p, r, _ ->
      assert {:ok, a} = Temperament.start_attempt(p.credentials, r)
      assert @denied = Communications.assessment_warning(p.credentials, a.id)
      shift(a, 673)
      assert {:ok, [{{_, id}, {:ok, :posted}}]} = Communications.run_assessment_reminders(nil)
      assert id == a.id
      assert {:ok, :posted} = Communications.execute_assessment_warning(a.id)

      assert {:ok, %{subject: "Assessment reminder", body: text}} =
               Communications.assessment_warning(p.credentials, a.id)

      assert text =~ "SAST"
      shift(a, 721)
      assert @denied = Communications.assessment_warning(p.credentials, a.id)
      assert {:ok, [{{_, ^id}, {:ok, :expired}}]} = Communications.run_assessment_reminders(nil)
      assert {:ok, %{state: :expired}} = Temperament.attempt_status(p.credentials, a.id)
      assert @denied = Temperament.start_attempt(p.credentials, r)

      assert {:ok, _} =
               Temperament.start_attempt(p.credentials, %{r | operation_id: Ecto.UUID.generate()})
    end)
  end

  alias NewYou.Commerce.OfferFixtures, as: Offers
  alias NewYou.Commerce.{OfferAdmission, AssessmentAdmissions}

  test "MG-341-02A Commerce withhold protects the original claim without permitting exercise" do
    P805.with_credential_fixture(fn ->
      f = with_publisher(parties())
      c = approved(f, package())
      assert {:ok, ^c} = Temperament.publish_candidate(f.publisher, c)
      p = Offers.verified_party()
      Offers.establish_clear_eligibility(p)

      assert :ok =
               SyntheticSuppression.allow_attempts(
                 proof(%{scope: :allow_attempts, subject_id: p.account_id})
               )

      purchase_id = dispute_assessment(p)

      r = %{
        author_id: f.author.id,
        purchase_id: purchase_id,
        locale: "en",
        binding: c,
        operation_id: Ecto.UUID.generate()
      }

      assert {:ok, a} = Temperament.start_attempt(p.credentials, r)

      assert {:ok, _} =
               Temperament.save_progress(p.credentials, a.id, edit(a, 0, %{"q1" => "o1"}))

      x = credit(p)

      assert {:ok, _} =
               Commerce.PaystackDisputeReconciliation.admit_known(
                 x.payment_id,
                 Offers.large_provider_id()
               )

      assert {:ok, {:ok, :withhold}} =
               Ash.transact(Commerce.Purchase, fn ->
                 Commerce.paystack_dispute_right_effect_locked(x.payment_id, :assessment)
               end)

      assert @denied = Temperament.resume_attempt(p.credentials, a.id)

      evidence =
        proof(%{scope: :assessment_technical_failure, attempt_id: a.id, claim_id: x.claim_id})

      assert {:ok, %{state: :recovery_required}} = Temperament.preserve_attempt(evidence)
      assert_held(p, r, a, x)
    end)
  end

  # Known disputes require a qualified TEST receipt. Bind synthetic evidence directly
  # through the owner actions without initializing a provider checkout.
  defp dispute_assessment(p) do
    Offers.publish!(:assessment)
    auth = Offers.parties(Offers.verified_party(), p)

    assert {:ok, accepted} =
             OfferAdmission.accept(auth, Offers.acceptance(Offers.quote!(auth, :assessment)))

    id = accepted.purchase_id
    reference = Ecto.UUID.generate()
    transaction = Offers.large_provider_id()

    receipt =
      Ash.create!(
        Commerce.HostedPaymentReceipt,
        %{
          source: :verify,
          integration: :voelgoedwinkel,
          digest: :crypto.hash(:sha256, reference),
          requested_reference: reference,
          reference: reference,
          transaction_id: transaction,
          amount_minor: accepted.terms.amount_minor,
          currency: accepted.terms.currency,
          outcome: :succeeded
        },
        action: :receive_evidence,
        authorize?: false
      )

    payment =
      Ash.create!(
        Commerce.VerifiedPayment,
        %{purchase_id: id, provider_receipt_id: receipt.id, provider_transaction_id: transaction},
        action: :apply,
        authorize?: false
      )

    Ash.update!(receipt, %{state: :qualified, classification: :applied},
      action: :classify,
      authorize?: false
    )

    assert :ok =
             AssessmentAdmissions.record_payment(
               Ash.get!(Commerce.Purchase, id, authorize?: false),
               :s1_fixture
             )

    source = %{purchase_id: id, payment_id: payment.id}

    consequence =
      Ash.create!(Commerce.PaymentConsequence, Map.put(source, :delivery_kind, :s1_fixture),
        action: :establish,
        authorize?: false
      )

    Ash.create!(
      PlanRight,
      Map.merge(source, %{recipient_id: p.account_id, component: :assessment}),
      action: :grant,
      authorize?: false
    )

    assert :ok = AssessmentAdmissions.acknowledge_credit(consequence.id)
    id
  end

  for first <- [:preserve, :correction, :suspension, :settlement] do
    @first first
    test "MG-341-02A #{@first} first, only a closed obligation clears the active fence" do
      P813HoldFixture.with_fixture(fn finance ->
        paid_attempt(3600, fn p, r, f ->
          assert {:ok, a} = Temperament.start_attempt(p.credentials, r)

          assert {:ok, _} =
                   Temperament.save_progress(p.credentials, a.id, edit(a, 0, %{"q1" => "o1"}))

          x = credit(p)

          evidence =
            proof(%{scope: :assessment_technical_failure, attempt_id: a.id, claim_id: x.claim_id})

          preserve = fn -> Temperament.preserve_attempt(evidence) end
          apply_refund = approved_refund(finance, f.paid)

          if @first == :suspension do
            suspended = Ash.update!(x, %{}, action: :suspend_component, authorize?: false)
            assert {:ok, %{state: :recovery_required}} = preserve.()
            assert_held(p, r, a, %{x | state: :suspended})
            Ash.update!(suspended, %{}, action: :restore_component, authorize?: false)
          end

          refund_id = order_correction(@first, preserve, apply_refund)
          refund = Ash.get!(Commerce.FixtureRefund, refund_id, authorize?: false)
          assert refund.state == :owed
          assert credit(p) == x
          if @first == :correction, do: assert_held(p, r, a, x)
          assert :ok = PaidFixtureBundle.settle!(f.paid, refund)
          assert @denied = preserve.()
          assert credit(p) == %{x | state: :ended}

          if @first == :settlement do
            assert [%{state: :active, recovery_required: false}] = rows(Attempt, p)
            shift(a, 721)
            assert {:ok, :expired} = Temperament.Attempts.expire(a.id)
          else
            assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
                     restart(p, a, "reconcile")

            assert {:ok, []} = Communications.run_assessment_reminders(nil)

            assert [%{state: :closed, recovery_required: false, answers: %{"q1" => "o1"}}] =
                     rows(Attempt, p)

            assert @denied = Temperament.Attempts.expire(a.id)
            assert credit(p) == %{x | state: :ended}
          end

          assert_new_admission(p, r, a)
        end)
      end)
    end
  end

  defp assert_held(p, r, a, x) do
    assert [held] = rows(Attempt, p)
    assert held.recovery_required and held.state == :active
    assert held.claim_id == x.claim_id and held.deadline == a.deadline
    assert @denied = Temperament.save_progress(p.credentials, a.id, edit(a, 1, %{"q1" => "o2"}))
    assert @denied = Temperament.resume_attempt(p.credentials, a.id)

    assert @denied =
             Temperament.start_attempt(p.credentials, %{r | operation_id: Ecto.UUID.generate()})

    assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
             restart(p, a, ["preserve", x.claim_id])

    assert rows(Attempt, p) == [held]
    assert credit(p) == x
  end

  defp order_correction(:preserve, preserve, apply_refund) do
    assert {{:ok, %{state: :recovery_required}}, {:ok, %{refund_id: id}}} =
             contend(preserve, apply_refund)

    assert {:ok, [{_, @denied}]} = Communications.run_assessment_reminders(nil)
    id
  end

  defp order_correction(:correction, preserve, apply_refund) do
    assert {{:ok, %{refund_id: id}}, {:ok, %{state: :recovery_required}}} =
             contend_at_commit(refund_holder(:refund, apply_refund), preserve)

    id
  end

  defp order_correction(first, _, apply_refund) when first in [:suspension, :settlement] do
    assert {:ok, %{refund_id: id}} = apply_refund.()
    id
  end

  defp assert_new_admission(p, r, a) do
    {request, right} = new_purchase(p, r)
    assert {:ok, b} = Temperament.start_attempt(p.credentials, request)
    assert b.id != a.id
    assert Ash.get!(Attempt, b.id, authorize?: false).right_id == right.id
  end

  # An independently paid purchase B and its own original right Y, through owners.
  defp new_purchase(p, r) do
    Offers.publish!(:assessment)
    auth = Offers.parties(Offers.verified_party(), p)

    assert {:ok, accepted} =
             OfferAdmission.accept(auth, Offers.acceptance(Offers.quote!(auth, :assessment)))

    assert {:ok, _} = Commerce.apply_payment_observation(Offers.payment(accepted))
    assert {:ok, consequence} = AssessmentAdmissions.open_credit_consequence(accepted.purchase_id)
    assert {:ok, right} = Entitlements.SyntheticAssessmentCredit.grant(consequence)
    assert :ok = AssessmentAdmissions.acknowledge_credit(consequence)
    {%{r | purchase_id: accepted.purchase_id, operation_id: Ecto.UUID.generate()}, right}
  end

  test "MG-341-05 cross-purchase admission leaves a due original attempt to its own source" do
    P813HoldFixture.with_fixture(fn finance ->
      paid_attempt(3600, fn p, r, f ->
        assert {:ok, a} = Temperament.start_attempt(p.credentials, r)

        assert {:ok, _} =
                 Temperament.save_progress(p.credentials, a.id, edit(a, 0, %{"q1" => "o1"}))

        # Lawful terminal correction of X: an approved, applied and settled refund.
        assert {:ok, %{refund_id: id}} = approved_refund(finance, f.paid).()
        refund = Ash.get!(Commerce.FixtureRefund, id, authorize?: false)
        assert :ok = PaidFixtureBundle.settle!(f.paid, refund)
        x = credit(p)
        assert x.state == :ended and x.claim_id
        shift(a, 721)

        assert [%{state: :active, recovery_required: false, claim_id: cycle} = held] =
                 rows(Attempt, p)

        assert cycle == x.claim_id
        {request, y} = new_purchase(p, r)
        parent = self()

        # Hold the original-source boundary in reconcile/1 lock order:
        # purchase A and right X first, then attempt A.
        holder =
          P805.independent_fixture_task(fn ->
            Ash.transact(Attempt, fn ->
              result =
                Entitlements.locked_attempt_claim(r.purchase_id, {p.account_id, x.id, cycle})

              send(parent, {:held, result})

              receive do
                :lock_attempt -> :ok
              after
                10_000 -> raise "holder timed out"
              end

              Ash.get(Attempt, a.id, lock: :for_update, authorize?: false)
            end)
          end)

        assert_receive {:held, {:error, :obsolete}}, 5_000

        contender =
          P805.independent_fixture_task(fn ->
            Temperament.start_attempt(p.credentials, request)
          end)

        admission = Task.yield(contender, 3_000)
        send(holder.pid, :lock_attempt)
        source = Task.await(holder, 15_000)
        outcome = {admission, source, admission || {:late, Task.await(contender, 15_000)}}

        assert {{:ok, @denied}, {:ok, {:ok, %Attempt{state: :active}}}, {:ok, @denied}} =
                 outcome

        assert rows(Attempt, p) == [held]
        assert reload(x) == x
        assert %{state: :held_unconsumed, claim_id: nil} = reload(y)
        assert @denied = Temperament.resume_attempt(p.credentials, a.id)

        # The existing original-source path settles A; B is then admissible.
        assert {:ok, :expired} = Temperament.Attempts.expire(a.id)
        assert [%{state: :expired, answers: %{"q1" => "o1"}, claim_id: ^cycle}] = rows(Attempt, p)
        assert reload(x) == x
        assert {:ok, b} = Temperament.start_attempt(p.credentials, request)
        assert {:ok, ^b} = Temperament.start_attempt(p.credentials, request)
        assert Ash.get!(Attempt, b.id, authorize?: false).right_id == y.id
        assert [%{id: active}] = Enum.filter(rows(Attempt, p), &(&1.state == :active))
        assert active == b.id
        assert %{state: :held_unconsumed, claim_id: nil} = reload(y)
      end)
    end)
  end

  defp reload(right), do: Ash.get!(PlanRight, right.id, authorize?: false)

  test "AC001/002/007/009/034/043/067/068/069 foreign, malformed and stale calls have no effect" do
    fixture(fn p, r, f ->
      other = f.payer.credentials
      assert @denied = Temperament.start_attempt(other, r)

      for bad <- [
            %{r | purchase_id: Ecto.UUID.generate()},
            %{r | locale: "de"},
            Map.put(r, :origin, :digital),
            %{r | binding: %{r.binding | version: 999}},
            %{r | operation_id: String.duplicate("private", 10000)}
          ] do
        assert @denied = Temperament.start_attempt(p.credentials, bad)
      end

      assert [] = rows(Attempt, p)
      assert {:ok, a} = Temperament.start_attempt(p.credentials, r)
      assert @denied = Temperament.attempt_status(other, a.id)

      assert {:error, :temperament_scope_unavailable} =
               Temperament.review_identity_reconciliation(p.account_id, f.payer.account_id)

      shift(a, 673)
      assert {:ok, :posted} = Communications.execute_assessment_warning(a.id)
      assert @denied = Communications.assessment_warning(other, a.id)
      restrict(p, :session)
      assert @denied = Temperament.save_progress(p.credentials, a.id, edit(a, 0, %{"q1" => "o1"}))
      assert @denied = Temperament.resume_attempt(p.credentials, a.id)
      assert @denied = Temperament.attempt_status(p.credentials, a.id)
      assert @denied = Communications.assessment_warning(p.credentials, a.id)
    end)
  end

  for change <- [:withdrawal, :deletion] do
    @change change
    test "AC036/070 terminal #{@change} erases private attempt and reminder" do
      fixture(fn p, r, _ ->
        assert {:ok, a} = Temperament.start_attempt(p.credentials, r)

        assert {:ok, _} =
                 Temperament.save_progress(p.credentials, a.id, edit(a, 0, %{"q1" => "o2"}))

        held = credit(p)
        assert held.claim_id

        assert {:error, :temperament_scope_unavailable} =
                 Temperament.review_identity_reconciliation(p.account_id, Ecto.UUID.generate())

        assert {:error, :entitlements_scope_unavailable} =
                 Entitlements.review_identity_reconciliation(p.account_id, Ecto.UUID.generate())

        shift(a, 673)
        assert {:ok, :posted} = Communications.execute_assessment_warning(a.id)
        assert {:ok, _} = Communications.assessment_warning(p.credentials, a.id)
        assert %{outcome: :posted} = receipt(a.id)

        case @change do
          :withdrawal ->
            assert :ok =
                     SyntheticSuppression.withdraw_attempts(
                       proof(%{scope: :withdraw_attempts, subject_id: p.account_id})
                     )

          :deletion ->
            restrict(p, :deletion)
        end

        assert [] = rows(Attempt, p)
        assert held == credit(p)
        assert @denied = Temperament.resume_attempt(p.credentials, a.id)
        assert @denied = Temperament.Attempts.expire(a.id)
        assert is_nil(receipt(a.id))
        assert @denied = Communications.execute_assessment_warning(a.id)
        assert @denied = Temperament.start_attempt(p.credentials, r)
      end)
    end
  end

  test "AC019/028/041/046/075 standalone right, failed admission and restart before and after inbox commit" do
    P805.with_credential_fixture(fn ->
      f = with_publisher(parties())
      c = approved(f, package())
      assert {:ok, ^c} = Temperament.publish_candidate(f.publisher, c)
      p = Offers.verified_party()
      Offers.establish_clear_eligibility(p)
      Offers.publish!(:assessment)
      auth = Offers.parties(Offers.verified_party(), p)

      assert {:ok, accepted} =
               OfferAdmission.accept(auth, Offers.acceptance(Offers.quote!(auth, :assessment)))

      assert {:ok, _} = NewYou.Commerce.apply_payment_observation(Offers.payment(accepted))

      assert {:ok, consequence} =
               AssessmentAdmissions.open_credit_consequence(accepted.purchase_id)

      assert {:ok, right} = NewYou.Entitlements.SyntheticAssessmentCredit.grant(consequence)
      assert :ok = AssessmentAdmissions.acknowledge_credit(consequence)
      before = rights(p)
      assert {[%{id: credit, state: :held_unconsumed}], _} = before
      assert credit == right.id

      r = %{
        author_id: f.author.id,
        purchase_id: accepted.purchase_id,
        locale: "af",
        binding: c,
        operation_id: Ecto.UUID.generate()
      }

      start = fn -> Temperament.start_attempt(p.credentials, r) end
      assert @denied = start.()

      assert :ok =
               SyntheticSuppression.allow_attempts(
                 proof(%{scope: :allow_attempts, subject_id: p.account_id})
               )

      prior = Ash.get!(AssessmentDeliveryEvidence, p.account_id, authorize?: false)

      assert {:ok, _} =
               set_delivery(p, :successful, %{
                 prior_evidence_id: prior.evidence_id,
                 successful_at: ~U[2020-02-29 21:55:00.000000Z]
               })

      P805.with_rejected_insert("temperament_attempts", fn reached? ->
        assert @denied = start.()
        assert reached?.()
      end)

      assert [] = rows(Attempt, p)
      assert {:ok, a} = start.()
      shift(a, 673)

      for prior <- [:pending, :posted] do
        {program, args} =
          NewYou.Proof.FreshMix.command(["run", "--no-compile", "test/proof/well336_restart.exs"])

        assert %{status: :ok, cleanup: :confirmed, marker: :s1_completed} =
                 NewYou.Proof.P815Port.run(
                   program,
                   args,
                   Jason.encode!(%{id: a.id, expected: prior}),
                   60_000
                 )
      end

      assert {:ok, %{subject: "Herinnering aan jou assessering", body: body}} =
               Communications.assessment_warning(p.credentials, a.id)

      assert body =~ "Jou onvoltooide assessering verval op "
      assert before == rights(p)
    end)
  end

  test "AC022/023/024/061 exact effective boundary and delayed expiry contend without credit effects" do
    fixture(fn p, r, _ ->
      before = rights(p)
      assert {:ok, a} = Temperament.start_attempt(p.credentials, r)
      assert Temperament.Attempts.open?(a, DateTime.add(a.deadline, -1, :microsecond))
      refute Temperament.Attempts.open?(a, a.deadline)
      refute Temperament.Attempts.open?(a, DateTime.add(a.deadline, 1, :microsecond))
      shift(a, 721)
      expire = fn -> Temperament.Attempts.expire(a.id) end
      post = fn -> Communications.execute_assessment_warning(a.id) end
      assert {{:ok, :expired}, @denied} = contend(expire, post)
      assert {:ok, :expired} = expire.()
      assert [%{state: :expired}] = rows(Attempt, p)
      assert is_nil(receipt(a.id))
      assert {:ok, []} = Communications.run_assessment_reminders(nil)
      assert before == rights(p)
    end)
  end

  test "AC027/028 unavailability denies and exact Johannesburg civil anniversary opens" do
    fixture(fn p, r, _ ->
      prior = Ash.get!(AssessmentDeliveryEvidence, p.account_id, authorize?: false)

      assert {:ok, unknown} =
               set_delivery(p, :unavailable, %{prior_evidence_id: prior.evidence_id})

      assert @denied = Temperament.start_attempt(p.credentials, r)
      assert [] = rows(Attempt, p)

      assert {:ok, _} =
               set_delivery(p, :successful, %{
                 prior_evidence_id: unknown.evidence_id,
                 successful_at: ~U[2024-02-29 21:59:59.000000Z]
               })

      assert {:ok, {:ok, history}} =
               Ash.transact(Attempt, fn ->
                 Temperament.latest_paid_assessment_delivery(p.account_id)
               end)

      assert history.anniversary == ~U[2025-02-28 21:59:59.000000Z]

      refute Temperament.Attempts.eligible?(
               history,
               DateTime.add(history.anniversary, -1, :microsecond)
             )

      assert Temperament.Attempts.eligible?(history, history.anniversary)
      assert {:ok, _} = Temperament.start_attempt(p.credentials, r)
    end)
  end

  test "AC009/062 suspended and ended source denies admission and obsolete warning" do
    fixture(fn p, r, _ ->
      {all, _} = rights(p)
      right = Enum.find(all, &(&1.component == :assessment))
      assert {:ok, held} = Ash.update(right, %{}, action: :suspend_component, authorize?: false)
      assert @denied = Temperament.start_attempt(p.credentials, r)

      assert {:ok, restored} =
               Ash.update(held, %{}, action: :restore_component, authorize?: false)

      assert {:ok, a} = Temperament.start_attempt(p.credentials, r)
      shift(a, 673)
      assert {:ok, _} = Ash.update(restored, %{}, action: :end_component, authorize?: false)
      assert @denied = Communications.execute_assessment_warning(a.id)
      assert @denied = Temperament.attempt_status(p.credentials, a.id)
      assert @denied = Temperament.start_attempt(p.credentials, r)
      assert %{outcome: :suppressed} = receipt(a.id)
      assert {:ok, []} = Communications.run_assessment_reminders(nil)
    end)
  end

  test "AC043/047/067/084 bounded diagnostics and an independently committed inbox replay" do
    question = "ac043-synthetic-saved-answer"
    option = "o1"
    <<_version, encoded_option::binary>> = :erlang.term_to_binary(option)

    subject =
      Enum.reduce(~w(questions en af), package(), fn section, subject ->
        update_in(subject, [section], fn questions ->
          {neutral_question, questions} = Map.pop!(questions, "q1")
          Map.put(questions, question, neutral_question)
        end)
      end)
      |> Map.put("scored", [question])

    check = fn p, r, _ ->
      sentinel = String.duplicate("private-sentinel", 4096)

      needles = [
        sentinel,
        question,
        inspect(option),
        encoded_option,
        r.operation_id,
        Ecto.UUID.dump!(r.operation_id),
        p.credentials.token
      ]

      handler = make_ref()

      :ok =
        :telemetry.attach(
          handler,
          [:new_you, :repo, :query],
          &__MODULE__.observe/4,
          {self(), needles}
        )

      try do
        log =
          ExUnit.CaptureLog.capture_log(fn ->
            for _ <- 1..32,
                do:
                  assert(
                    @denied =
                      Temperament.start_attempt(
                        p.credentials,
                        put_in(r.binding.reviews["af"], sentinel)
                      )
                  )

            assert {:ok, a} = Temperament.start_attempt(p.credentials, r)

            assert @denied =
                     Temperament.save_progress(
                       p.credentials,
                       a.id,
                       edit(a, 0, %{question => sentinel})
                     )

            answers = %{question => option}

            assert {:ok, %{revision: 1, answers: ^answers}} =
                     Temperament.save_progress(p.credentials, a.id, edit(a, 0, answers))

            send(self(), {:admitted, a})
          end)

        assert :binary.match(log, needles) == :nomatch
        refute_received :leaked
        NewYou.Repo.query!("SELECT $1::text", [sentinel], log: false)
        assert_received :leaked
        NewYou.Repo.query!("SELECT $1::text", [question], log: false)
        assert_received :leaked
        NewYou.Repo.query!("SELECT $1::text", [option], log: false)
        assert_received :leaked
      after
        :telemetry.detach(handler)
      end

      assert_received {:admitted, a}
      shift(a, 673)
      post = fn -> Communications.execute_assessment_warning(a.id) end
      assert {{:ok, :posted}, {:ok, :posted}} = contend(post, post)
      assert %{outcome: :posted} = receipt(a.id)
      assert {:ok, []} = Communications.run_assessment_reminders(nil)
    end

    P805.with_credential_fixture(fn -> paid_attempt(3600, check, subject) end)
  end

  def observe(_, _, metadata, {owner, needles}) do
    if self() == owner and :binary.match(:erlang.term_to_binary(metadata), needles) != :nomatch,
      do: send(owner, :leaked)
  end

  defp shift(a, hours) do
    start = DateTime.add(a.started_at, -hours, :hour)

    NewYou.Repo.query!(
      "UPDATE temperament_attempts SET started_at=$1, warning_at=$2, deadline=$3 WHERE id=$4",
      [
        start,
        DateTime.add(start, 672, :hour),
        DateTime.add(start, 720, :hour),
        Ecto.UUID.dump!(a.id)
      ]
    )
  end

  test "MG-336-01 lost admission ACK survives retirement only for the original operation" do
    fixture(fn p, r, f ->
      before = rights(p)
      assert {:ok, a} = Temperament.start_attempt(p.credentials, r)
      original = rows(Attempt, p)
      assert {:ok, :retired} = Temperament.retire_candidate(f.publisher, r.binding)
      assert {:ok, ^a} = Temperament.start_attempt(p.credentials, r)

      for changed <- [
            %{r | locale: "af"},
            %{r | operation_id: Ecto.UUID.generate()},
            put_in(r.binding.version, 99)
          ] do
        assert @denied = Temperament.start_attempt(p.credentials, changed)
      end

      assert {:ok, :withdrawn} = Temperament.withdraw_candidate(f.publisher, r.binding)
      assert @denied = Temperament.start_attempt(p.credentials, r)
      assert original == rows(Attempt, p)
      assert before == rights(p)
    end)
  end

  test "MG-336-02 withdrawal settles the due obligation once" do
    fixture(fn p, r, f ->
      assert {:ok, a} = Temperament.start_attempt(p.credentials, r)
      shift(a, 673)
      assert {:ok, :withdrawn} = Temperament.withdraw_candidate(f.publisher, r.binding)
      assert @denied = Communications.execute_assessment_warning(a.id)
      assert %{outcome: :suppressed} = receipt(a.id)
      assert {:ok, []} = Communications.run_assessment_reminders(nil)
      assert @denied = Communications.assessment_warning(p.credentials, a.id)
    end)
  end

  for effect <- [:admission, :retry, :status, :post, :inbox, :save, :resume] do
    @effect effect
    test "MG-336-03 reviewer expires during a real later lock wait for #{@effect}" do
      fixture(5, fn p, r, f ->
        start = fn -> Temperament.start_attempt(p.credentials, r) end

        a =
          if @effect != :admission do
            assert {:ok, a} = start.()
            shift(a, 673)
            a
          end

        if @effect == :inbox,
          do: assert({:ok, :posted} = Communications.execute_assessment_warning(a.id))

        effect =
          case @effect do
            :save ->
              fn ->
                Temperament.save_progress(p.credentials, a.id, edit(a, 0, %{"q1" => "o1"}))
              end

            :resume ->
              fn -> Temperament.resume_attempt(p.credentials, a.id) end

            :status ->
              fn -> Temperament.attempt_status(p.credentials, a.id) end

            :post ->
              fn -> Communications.execute_assessment_warning(a.id) end

            :inbox ->
              fn -> Communications.assessment_warning(p.credentials, a.id) end

            _ ->
              start
          end

        deadline =
          Ash.get!(NewYou.Identity.IdentityGrant, f.en.grant_id, authorize?: false).expires_at

        lock = fn ->
          Ash.get!(NewYou.Privacy.SyntheticDeletionScope, p.account_id,
            lock: :for_update,
            authorize?: false
          )
        end

        before = rows(Attempt, p)

        assert {_, @denied} =
                 contend(lock, effect, fn ->
                   now = DateTime.utc_now()
                   assert DateTime.before?(now, deadline)
                   Process.sleep(DateTime.diff(deadline, now, :millisecond) + 5)
                 end)

        if @effect == :post, do: assert(is_nil(receipt(a.id)))
        assert rows(Attempt, p) == before
      end)
    end
  end

  test "MG-336-04 actual status and exact replay at one microsecond either side of deadline" do
    fixture(fn p, r, _ ->
      before = rights(p)
      assert {:ok, a} = Temperament.start_attempt(p.credentials, r)

      for offset <- [-1, 0, 1] do
        Process.put(
          {Temperament.Attempts, :clock},
          DateTime.add(a.deadline, offset, :microsecond)
        )

        expected = if offset < 0, do: :active, else: :expired
        assert {:ok, status} = Temperament.attempt_status(p.credentials, a.id)
        assert status == %{a | state: expected}
        retry = Temperament.start_attempt(p.credentials, r)
        assert retry == if(offset < 0, do: {:ok, a}, else: @denied)
        assert [row] = rows(Attempt, p)
        assert row.deadline == a.deadline and row.id == a.id
        assert before == rights(p)
      end
    end)
  end

  test "MG-336-02 restriction, unavailable history and a failed receipt remain retryable" do
    fixture(fn p, r, _ ->
      before = rights(p)
      assert {:ok, a} = Temperament.start_attempt(p.credentials, r)
      shift(a, 673)
      right = Enum.find(elem(before, 0), &(&1.component == :assessment))
      held = Ash.update!(right, %{}, action: :suspend_component, authorize?: false)
      save = fn -> Temperament.save_progress(p.credentials, a.id, edit(a, 0, %{"q1" => "o1"})) end
      assert @denied = save.()
      assert @denied = Communications.execute_assessment_warning(a.id)
      assert is_nil(receipt(a.id))
      Ash.update!(held, %{}, action: :restore_component, authorize?: false)
      prior = Ash.get!(AssessmentDeliveryEvidence, p.account_id, authorize?: false)

      assert {:ok, unknown} =
               set_delivery(p, :unavailable, %{prior_evidence_id: prior.evidence_id})

      assert @denied = Communications.execute_assessment_warning(a.id)
      assert @denied = save.()
      assert @denied = Temperament.resume_attempt(p.credentials, a.id)
      assert is_nil(receipt(a.id))

      assert {:ok, _} =
               set_delivery(p, :successful, %{
                 prior_evidence_id: unknown.evidence_id,
                 successful_at: ~U[2024-02-29 21:59:59.000000Z]
               })

      assert {:ok, _} = save.()

      P805.with_rejected_insert("communications_assessment_reminders", fn reached? ->
        assert @denied = Communications.execute_assessment_warning(a.id)
        assert reached?.()
      end)

      assert is_nil(receipt(a.id))
      assert {:ok, [{_, {:ok, :posted}}]} = Communications.run_assessment_reminders(nil)
      assert {:ok, :posted} = Communications.execute_assessment_warning(a.id)
      assert %{outcome: :posted} = receipt(a.id)
      assert {:ok, []} = Communications.run_assessment_reminders(nil)
    end)
  end

  test "MG-336-04 AC036 an attempt alone fences either reconciliation direction" do
    P805.with_credential_fixture(fn ->
      p = Offers.verified_party()
      other = Offers.verified_party()
      assert {:ok, _} = Temperament.review_identity_reconciliation(p.account_id, other.account_id)
      isolated_attempt(p, DateTime.utc_now())

      for {a, b} <- [{p, other}, {other, p}] do
        assert {:error, :temperament_scope_unavailable} =
                 Temperament.review_identity_reconciliation(a.account_id, b.account_id)
      end
    end)
  end

  for order <- [:start, :withdraw] do
    @first order
    test "MG-336-04 AC036 first attempt contends with withdrawal, #{@first} first" do
      fixture(fn p, r, _ ->
        before = rights(p)
        start = fn -> Temperament.start_attempt(p.credentials, r) end

        withdraw = fn ->
          SyntheticSuppression.withdraw_attempts(
            proof(%{scope: :withdraw_attempts, subject_id: p.account_id})
          )
        end

        if @first == :start do
          assert {{:ok, _}, :ok} = contend(start, withdraw)
        else
          assert {:ok, @denied} = contend(withdraw, start)
        end

        assert [] = rows(Attempt, p)
        assert @denied = start.()
        assert rights(p) == before
      end)
    end
  end

  test "MG-336-04 AC047/084 continue beyond sixteen tied unavailable warnings" do
    fixture(fn p, r, _ ->
      assert {:ok, a} = Temperament.start_attempt(p.credentials, r)
      shift(a, 673)
      started = DateTime.add(DateTime.utc_now(), -674, :hour)
      ids = for _ <- 1..16, do: isolated_attempt(Offers.verified_party(), started).id
      assert {:ok, page} = Communications.run_assessment_reminders(nil)
      assert Enum.map(page, fn {{_, id}, @denied} -> id end) == Enum.sort(ids)
      cursor = elem(List.last(page), 0)

      assert {:ok, [{{_, id} = last, {:ok, :posted}}]} =
               Communications.run_assessment_reminders(cursor)

      assert id == a.id
      assert {:ok, []} = Communications.run_assessment_reminders(last)
      assert {:ok, ^page} = Communications.run_assessment_reminders(nil)
    end)
  end

  # A retained row without any other Temperament or purchase evidence.
  defp isolated_attempt(p, start) do
    Ash.create!(
      Attempt,
      %{
        recipient_id: p.account_id,
        purchase_id: Ecto.UUID.generate(),
        author_id: Ecto.UUID.generate(),
        candidate_id: Ecto.UUID.generate(),
        right_id: Ecto.UUID.generate(),
        operation_id: Ecto.UUID.generate(),
        locale: "en",
        started_at: start,
        warning_at: DateTime.add(start, 672, :hour),
        deadline: DateTime.add(start, 720, :hour)
      },
      action: :start,
      authorize?: false
    )
  end

  defp fixture(seconds \\ 3600, run) do
    P805.with_credential_fixture(fn -> paid_attempt(seconds, run) end)
  end

  test "WELL-341 AC034/074 pinned AF partial answers resume without replacing earlier answers" do
    neutral = package()

    subject =
      Enum.reduce(~w(questions en af), neutral, fn key, acc ->
        put_in(acc, [key, "q2"], neutral[key]["q1"])
      end)
      |> Map.put("scored", ["q1", "q2"])

    P805.with_credential_fixture(fn ->
      paid_attempt(
        3600,
        fn p, r, _ ->
          assert {:ok, a} = Temperament.start_attempt(p.credentials, %{r | locale: "af"})

          assert {:ok, partial} =
                   Temperament.save_progress(p.credentials, a.id, edit(a, 0, %{"q2" => "o2"}))

          assert partial.answers == %{"q2" => "o2"}
          assert {:ok, ^partial} = Temperament.resume_attempt(p.credentials, a.id)

          assert {:ok, complete} =
                   Temperament.save_progress(p.credentials, a.id, edit(a, 1, %{"q1" => "o1"}))

          assert complete.answers == %{"q2" => "o2", "q1" => "o1"}
          assert complete.locale == "af"
        end,
        subject
      )
    end)
  end

  # Actual native storage witness only: no accepted-submission owner, scorer,
  # report or consumer route is present. The fixture supplies its known pin.
  defp freeze_storage(row, binding, attrs \\ %{}, opts \\ [authorize?: false]) do
    defaults = %{
      accepted_at: DateTime.utc_now(),
      submission_operation_id: Ecto.UUID.generate(),
      expected_candidate_digest: binding.digest,
      expected_revision: row.revision,
      expected_claim_id: row.claim_id,
      expected_candidate_id: row.candidate_id
    }

    Ash.update(row, Map.merge(defaults, attrs), Keyword.put(opts, :action, :freeze_storage))
  end

  # Ash update results and read records carry different transient metadata.
  # Compare every declared persisted attribute, not struct/load state.
  defp storage_fields(row) do
    attrs = Enum.map(Ash.Resource.Info.attributes(Attempt), & &1.name)
    Map.take(row, attrs)
  end

  defp assert_storage_row(party, expected) do
    assert [persisted] = rows(Attempt, party)
    assert storage_fields(persisted) == storage_fields(expected)
  end

  test "WELL-603 stored freeze is distinct from recovery and fences old participant and worker actions" do
    fixture(fn p, r, f ->
      assert {:ok, a} = Temperament.start_attempt(p.credentials, r)

      assert {:ok, _} =
               Temperament.save_progress(p.credentials, a.id, edit(a, 0, %{"q1" => "o1"}))

      assert [row] = rows(Attempt, p)
      original_right = credit(p)
      original_history = Ash.get!(AssessmentDeliveryEvidence, p.account_id, authorize?: false)

      assert {:error, _} = freeze_storage(row, r.binding, %{}, authorize?: true)
      assert {:error, _} = freeze_storage(row, r.binding, %{expected_revision: 0})

      assert {:error, _} =
               freeze_storage(row, r.binding, %{expected_claim_id: Ecto.UUID.generate()})

      assert {:error, _} =
               freeze_storage(row, r.binding, %{expected_candidate_id: Ecto.UUID.generate()})

      assert {:error, _} = freeze_storage(row, r.binding, %{accepted_at: row.deadline})

      assert {:error, _} =
               freeze_storage(row, r.binding, %{
                 accepted_at: DateTime.add(row.started_scoring_at, -1, :microsecond)
               })

      assert {:error, _} = freeze_storage(row, r.binding, %{expected_candidate_digest: "invalid"})

      assert {:error, _} =
               freeze_storage(row, r.binding, %{
                 expected_candidate_digest: String.duplicate("f", 64)
               })

      assert [^row] = rows(Attempt, p)

      submitted = %{
        submission_operation_id: Ecto.UUID.generate(),
        accepted_at: DateTime.utc_now()
      }

      assert {:ok, frozen} = freeze_storage(row, r.binding, submitted)
      assert frozen.frozen_revision == row.revision
      assert frozen.accepted_at == submitted.accepted_at
      assert frozen.submission_operation_id == submitted.submission_operation_id
      assert frozen.frozen_candidate_digest == r.binding.digest
      assert frozen.state == :active and not frozen.recovery_required
      assert frozen.answers == row.answers and frozen.claim_id == row.claim_id

      assert {:error, _} = freeze_storage(row, r.binding, submitted)
      assert {:error, _} = freeze_storage(frozen, r.binding)
      assert_storage_row(p, frozen)

      assert @denied = Temperament.resume_attempt(p.credentials, a.id)
      assert @denied = Temperament.attempt_status(p.credentials, a.id)
      assert @denied = Temperament.start_attempt(p.credentials, r)

      assert @denied =
               Temperament.start_attempt(p.credentials, %{r | operation_id: Ecto.UUID.generate()})

      assert @denied =
               Temperament.save_progress(
                 p.credentials,
                 a.id,
                 edit(a, row.revision, %{"q1" => "o2"})
               )

      evidence =
        proof(%{scope: :assessment_technical_failure, attempt_id: a.id, claim_id: row.claim_id})

      assert @denied = Temperament.preserve_attempt(evidence)

      for action <- [:preserve, :expire, :close_obligation] do
        assert {:error, _} = Ash.update(frozen, %{}, action: action, authorize?: false)
      end

      assert {:error, _} =
               Ash.update(frozen, %{revision: row.revision + 1},
                 action: :save_progress,
                 authorize?: false
               )

      Process.put({Temperament.Attempts, :clock}, row.deadline)
      assert {:ok, []} = Temperament.Attempts.due(nil)
      assert @denied = Temperament.Attempts.expire(a.id)
      assert @denied = Communications.execute_assessment_warning(a.id)
      assert @denied = Temperament.Attempts.reconcile(a.id)
      assert is_nil(receipt(a.id))
      assert_storage_row(p, frozen)
      assert original_right == credit(p)

      assert original_history ==
               Ash.get!(AssessmentDeliveryEvidence, p.account_id, authorize?: false)

      assert {:error, :temperament_scope_unavailable} =
               Temperament.review_identity_reconciliation(p.account_id, f.payer.account_id)

      restrict(p, :deletion)
      assert [] = rows(Attempt, p)
      assert {:error, _} = freeze_storage(frozen, r.binding, submitted)
      assert original_right == credit(p)
    end)
  end

  test "WELL-603 actual independent transactions permit one storage freeze, rollback leaves no tuple" do
    fixture(fn p, r, _ ->
      assert {:ok, a} = Temperament.start_attempt(p.credentials, r)

      assert {:ok, _} =
               Temperament.save_progress(p.credentials, a.id, edit(a, 0, %{"q1" => "o1"}))

      assert [row] = rows(Attempt, p)

      assert {:error, _} =
               Ash.transact(Attempt, fn ->
                 assert {:ok, _} = freeze_storage(row, r.binding)
                 send(self(), :storage_rollback_requested)
                 Ash.DataLayer.rollback(Attempt, :abort_storage)
               end)

      assert_receive :storage_rollback_requested
      assert [^row] = rows(Attempt, p)
      first = fn -> freeze_storage(row, r.binding) end
      second = fn -> freeze_storage(row, r.binding) end
      assert {{:ok, winner}, {:error, _}} = contend(first, second)
      assert_storage_row(p, winner)
      assert winner.frozen_revision == row.revision
      assert winner.answers == row.answers

      task =
        P805.independent_fixture_task(fn ->
          Ash.get!(Attempt, row.id, authorize?: false)
        end)

      assert storage_fields(Task.await(task)) == storage_fields(winner)
    end)
  end

  for winner <- [:freeze, :edit] do
    @storage_race_winner winner
    test "WELL-603 storage vs edit independent transaction #{@storage_race_winner} wins" do
      fixture(fn p, r, _ ->
        assert {:ok, a} = Temperament.start_attempt(p.credentials, r)

        assert {:ok, _} =
                 Temperament.save_progress(p.credentials, a.id, edit(a, 0, %{"q1" => "o1"}))

        assert [row] = rows(Attempt, p)
        freeze = fn -> freeze_storage(row, r.binding) end

        save = fn ->
          Temperament.save_progress(p.credentials, a.id, edit(a, row.revision, %{"q1" => "o2"}))
        end

        case @storage_race_winner do
          :freeze ->
            assert {{:ok, frozen}, @denied} = contend(freeze, save)
            assert_storage_row(p, frozen)
            assert frozen.answers == row.answers and frozen.frozen_revision == row.revision

            assert {:error, _} =
                     Ash.update(row, %{revision: row.revision + 1},
                       action: :save_progress,
                       authorize?: false
                     )

          :edit ->
            assert {{:ok, _}, {:error, _}} = contend(save, freeze)
            assert [edited] = rows(Attempt, p)
            assert edited.revision == row.revision + 1
            assert edited.answers == %{"q1" => "o2"}
            assert is_nil(edited.accepted_at) and is_nil(edited.frozen_revision)
        end
      end)
    end
  end

  defp paid_attempt(seconds, run, subject \\ package()) do
    f = with_publisher(parties(seconds))
    c = approved(f, subject)
    assert {:ok, ^c} = Temperament.publish_candidate(f.publisher, c)

    PaidFixtureBundle.with_paid_bundle(fn paid ->
      p = paid.recipient
      grant = proof(%{scope: :allow_attempts, subject_id: p.account_id})
      assert :ok = SyntheticSuppression.allow_attempts(grant)

      run.(
        p,
        %{
          purchase_id: paid.accepted.purchase_id,
          author_id: f.author.id,
          binding: c,
          locale: "en",
          operation_id: Ecto.UUID.generate()
        },
        Map.merge(f, %{payer: paid.payer, paid: paid})
      )
    end)
  end
end
