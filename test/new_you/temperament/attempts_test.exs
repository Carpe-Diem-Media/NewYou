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

  defp submission_request(a, revision) do
    %{
      binding: a.binding,
      locale: a.locale,
      revision: revision,
      operation_id: Ecto.UUID.generate()
    }
  end

  defp refund_fields(f, scope, component) do
    paid = f.paid

    %{
      scope: scope,
      purchase_id: paid.accepted.purchase_id,
      quote_id: paid.accepted.terms.quote_id,
      payment_id: paid.payment.id,
      transaction_id: paid.payment.fixture_transaction_id,
      payer_id: paid.payer.account_id,
      recipient_id: paid.recipient.account_id,
      amount_minor:
        Commerce.OfferAdmission.accepted_component_minor(paid.accepted.terms, component),
      currency: "ZAR",
      allocation: component
    }
  end

  defp ordinary_refund(
         f,
         scope \\ :ordinary_assessment_refund_authorization,
         component \\ :assessment
       ) do
    assert {:ok, refund} =
             Commerce.authorize_fixture_refund(
               f.payer.credentials,
               proof(refund_fields(f, scope, component))
             )

    assert {:ok, reserved} = Commerce.reserve_fixture_refund(f.payer.credentials, refund.id)
    reserved
  end

  defp cutoff(purchase_id) do
    Ash.get!(Commerce.AssessmentAdmission, purchase_id, authorize?: false).ordinary_refund_cutoff_at
  end

  defp prepared_result(a) do
    require Ash.Query

    NewYou.Temperament.AssessmentResult
    |> Ash.Query.filter(attempt_id == ^a.id)
    |> Ash.read_one!(authorize?: false)
  end

  defp sql_rejected(statement, params) do
    assert {:error, %Postgrex.Error{postgres: %{code: :check_violation}}} =
             NewYou.Repo.query(statement, params, log: false)
  end

  test "WELL-609 inert storage alone cannot establish a financial cutoff or result" do
    fixture(fn p, r, _ ->
      assert {:ok, a} = Temperament.start_attempt(p.credentials, r)

      assert {:ok, _} =
               Temperament.save_progress(p.credentials, a.id, edit(a, 0, %{"q1" => "o1"}))

      assert [row] = rows(Attempt, p)
      assert {:ok, frozen} = freeze_storage(row, r.binding)
      assert is_nil(frozen.frozen_method_id)
      assert @denied = Temperament.recover_submission(p.credentials, a.id)

      assert {:error, _} =
               Ash.transact(Commerce.Purchase, fn ->
                 Commerce.AssessmentAdmissions.record_ordinary_cutoff_locked(
                   row.purchase_id,
                   row.right_id,
                   row.claim_id
                 )
               end)

      assert is_nil(cutoff(row.purchase_id))
      assert is_nil(prepared_result(a))
    end)
  end

  test "WELL-609 ordinary request alone permits exact owner submit and immutable recoverable result" do
    fixture(fn p, r, f ->
      refund = ordinary_refund(f)
      assert refund.ordinary_assessment? and refund.state == :reserved and is_nil(refund.claim_id)

      assert {:ok, a} = Temperament.start_attempt(p.credentials, r)
      incomplete = submission_request(a, 0)
      assert @denied = Temperament.submit_attempt(p.credentials, a.id, incomplete)
      assert is_nil(cutoff(r.purchase_id))
      assert is_nil(prepared_result(a))

      assert {:ok, _} =
               Temperament.save_progress(p.credentials, a.id, edit(a, 0, %{"q1" => "o1"}))

      right = credit(p)
      history = Ash.get!(AssessmentDeliveryEvidence, p.account_id, authorize?: false)
      request = submission_request(a, 1)
      assert @denied = Temperament.submit_attempt(f.payer.credentials, a.id, request)
      assert @denied = Temperament.submit_attempt(p.credentials, a.id, %{request | revision: 0})
      assert @denied = Temperament.submit_attempt(p.credentials, a.id, %{request | locale: "af"})
      assert {:ok, receipt} = Temperament.submit_attempt(p.credentials, a.id, request)
      assert receipt.state == :accepted_pending and receipt.operation_id == request.operation_id
      assert cutoff(r.purchase_id) == receipt.accepted_at
      assert right == credit(p)
      assert is_nil(prepared_result(a))
      assert {:ok, ^receipt} = Temperament.submit_attempt(p.credentials, a.id, request)

      assert @denied =
               Temperament.submit_attempt(p.credentials, a.id, %{
                 request
                 | operation_id: Ecto.UUID.generate()
               })

      assert @denied = Temperament.save_progress(p.credentials, a.id, edit(a, 1, %{"q1" => "o2"}))

      assert @denied =
               Temperament.start_attempt(p.credentials, %{r | operation_id: Ecto.UUID.generate()})

      assert {:error, :refund_unavailable} =
               Commerce.dispatch_fixture_refund(f.payer.credentials, refund.id)

      assert %{state: :reserved, claim_id: nil} =
               Ash.get!(Commerce.FixtureRefund, refund.id, authorize?: false)

      tag = f.paid.tag
      refute_receive {^tag, "POST", "/refund", _, _}

      Process.put({Temperament.Attempts, :clock}, a.deadline)
      assert {:ok, ^receipt} = Temperament.submit_attempt(p.credentials, a.id, request)
      assert @denied = Temperament.Attempts.expire(a.id)

      assert {:error, _} =
               Ash.transact(Attempt, fn ->
                 assert {:ok, %{state: :result_prepared}} =
                          Temperament.recover_submission(p.credentials, a.id)

                 assert prepared_result(a)
                 send(self(), :result_rollback_requested)
                 Ash.DataLayer.rollback(Attempt, :result_abort)
               end)

      assert_receive :result_rollback_requested
      assert is_nil(prepared_result(a))
      assert cutoff(r.purchase_id) == receipt.accepted_at

      recover = fn -> Temperament.recover_submission(p.credentials, a.id) end

      assert {first_result, second_result} =
               contend(recover, recover, fn -> assert is_nil(prepared_result(a)) end)

      assert {:ok, %{state: :result_prepared, id: id}} = first_result
      assert id == a.id and second_result == first_result
      result = prepared_result(a)
      assert result.submission_operation_id == request.operation_id
      assert result.frozen_revision == request.revision
      candidate = Ash.get!(NewYou.Temperament.Candidate, r.binding.id, authorize?: false)
      assert result.locale == a.locale and result.candidate_id == candidate.id

      assert result.candidate_digest == candidate.digest and
               result.candidate_version == candidate.version

      assert result.method_id == "neutral-test-v1" and result.method_version == candidate.version

      digest = fn term ->
        Base.encode16(:crypto.hash(:sha256, :erlang.term_to_binary(term, [:deterministic])),
          case: :lower
        )
      end

      exact_method = %{
        id: "neutral-test-v1",
        version: candidate.version,
        policy: :equal_unit,
        axes: ~w(a b c d),
        locale_digests: %{
          "en" => digest.(candidate.subject["en"]),
          "af" => digest.(candidate.subject["af"])
        },
        questions: %{"q1" => %{"o1" => "a", "o2" => "b", "o3" => "c", "o4" => "d"}}
      }

      assert result.method_digest == digest.(exact_method)
      assert result.source_digest == exact_method.locale_digests["en"]
      assert result.projection["raw"] == %{"a" => 1, "b" => 0, "c" => 0, "d" => 0}

      assert result.projection["fractions"] == %{
               "a" => [1, 1],
               "b" => [0, 1],
               "c" => [0, 1],
               "d" => [0, 1]
             }

      assert result.projection["rank_groups"] == [["a"], ["b", "c", "d"]]

      # The real database must reject incorrect provenance even beneath the
      # private Ash actions, and permit neither score mutation nor cutoff reset.
      attempt_id = Ecto.UUID.dump!(a.id)
      purchase_id = Ecto.UUID.dump!(r.purchase_id)

      for {column, wrong} <- [
            {"submission_operation_id", "uuid_generate_v7()"},
            {"candidate_version", "candidate_version + 1"},
            {"method_digest", "repeat('f', 64)"},
            {"source_digest", "repeat('e', 64)"}
          ] do
        columns =
          ~w(attempt_id submission_operation_id candidate_id candidate_version candidate_digest method_id method_version method_digest source_digest locale frozen_revision accepted_at projection)

        select = Enum.map_join(columns, ",", fn c -> if c == column, do: wrong, else: c end)

        sql_rejected(
          "INSERT INTO temperament_assessment_results (" <>
            Enum.join(columns, ",") <>
            ") SELECT " <> select <> " FROM temperament_assessment_results WHERE attempt_id=$1",
          [attempt_id]
        )
      end

      sql_rejected(
        "UPDATE temperament_assessment_results SET projection=projection WHERE attempt_id=$1",
        [attempt_id]
      )

      sql_rejected(
        "UPDATE temperament_attempts SET frozen_method_digest=repeat('f',64) WHERE id=$1",
        [attempt_id]
      )

      sql_rejected("UPDATE temperament_attempts SET answers='{}'::jsonb WHERE id=$1", [attempt_id])

      sql_rejected(
        "UPDATE commerce_assessment_admissions SET ordinary_refund_cutoff_at=NULL WHERE purchase_id=$1",
        [purchase_id]
      )

      sql_rejected(
        "UPDATE commerce_assessment_admissions SET ordinary_refund_cutoff_at=ordinary_refund_cutoff_at+interval '1 second' WHERE purchase_id=$1",
        [purchase_id]
      )

      task =
        P805.independent_fixture_task(fn ->
          Temperament.recover_submission(p.credentials, a.id)
        end)

      assert {:ok, %{state: :result_prepared, id: ^id}} = Task.await(task)
      assert prepared_result(a).id == result.id
      assert prepared_result(a).projection == result.projection
      assert right == credit(p)
      assert history == Ash.get!(AssessmentDeliveryEvidence, p.account_id, authorize?: false)
      assert @denied = Temperament.recover_submission(f.payer.credentials, a.id)

      assert {:error, :temperament_scope_unavailable} =
               Temperament.review_identity_reconciliation(p.account_id, f.payer.account_id)

      restrict(p, :deletion)
      assert [] = rows(Attempt, p)
      assert is_nil(prepared_result(a))
      assert @denied = Temperament.submit_attempt(p.credentials, a.id, request)
      assert @denied = Temperament.recover_submission(p.credentials, a.id)
      assert cutoff(r.purchase_id) == receipt.accepted_at

      assert {:error, _} =
               Ash.transact(Commerce.Purchase, fn ->
                 Commerce.AssessmentAdmissions.ordinary_refund_open_locked(r.purchase_id)
               end)
    end)
  end

  # Reuse the existing physically fresh Mix/BEAM harness and its verified
  # process-group cleanup, writing only TEST fixture credentials over stdin.
  defp restart_result(p, a, cut) do
    {program, args} =
      NewYou.Proof.FreshMix.command([
        "run",
        "--no-compile",
        "test/proof/well609_result_restart.exs"
      ])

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

  defp accepted_for_restart(p, r) do
    assert {:ok, a} = Temperament.start_attempt(p.credentials, r)
    assert {:ok, _} = Temperament.save_progress(p.credentials, a.id, edit(a, 0, %{"q1" => "o1"}))

    assert {:ok, accepted} =
             Temperament.submit_attempt(p.credentials, a.id, submission_request(a, 1))

    assert accepted.state == :accepted_pending
    assert [row] = rows(Attempt, p)
    assert is_nil(prepared_result(a))
    assert cutoff(r.purchase_id) == accepted.accepted_at

    {a, accepted, row, credit(p),
     Ash.get!(AssessmentDeliveryEvidence, p.account_id, authorize?: false)}
  end

  defp assert_restart_result_receipt(p, a, r, accepted, row, right, history, result) do
    assert result.attempt_id == a.id and result.submission_operation_id == accepted.operation_id

    assert result.frozen_revision == accepted.revision and
             result.accepted_at == accepted.accepted_at

    assert result.method_digest == row.frozen_method_digest
    assert result.source_digest == row.frozen_source_digest
    assert result.candidate_digest == row.frozen_candidate_digest
    assert result.projection["raw"] == %{"a" => 1, "b" => 0, "c" => 0, "d" => 0}

    assert result.projection["fractions"] == %{
             "a" => [1, 1],
             "b" => [0, 1],
             "c" => [0, 1],
             "d" => [0, 1]
           }

    assert result.projection["rank_groups"] == [["a"], ["b", "c", "d"]]
    assert history.status == :none
    assert storage_fields(Ash.get!(Attempt, a.id, authorize?: false)) == storage_fields(row)
    assert cutoff(r.purchase_id) == accepted.accepted_at
    assert credit(p) == right
    assert history == Ash.get!(AssessmentDeliveryEvidence, p.account_id, authorize?: false)

    assert @denied =
             Temperament.start_attempt(p.credentials, %{r | operation_id: Ecto.UUID.generate()})
  end

  @tag timeout: 180_000
  test "WELL-609 actual BEAM loss before result commit preserves accepted obligation and fresh recovery" do
    fixture(fn p, r, _ ->
      {a, accepted, row, right, history} = accepted_for_restart(p, r)
      assert %{status: :interrupted, cleanup: :confirmed} = restart_result(p, a, "before")
      assert is_nil(prepared_result(a))
      assert storage_fields(Ash.get!(Attempt, a.id, authorize?: false)) == storage_fields(row)
      assert credit(p) == right and cutoff(r.purchase_id) == accepted.accepted_at

      assert @denied =
               Temperament.start_attempt(p.credentials, %{r | operation_id: Ecto.UUID.generate()})

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               restart_result(p, a, "retry")

      result = prepared_result(a)
      assert_restart_result_receipt(p, a, r, accepted, row, right, history, result)
    end)
  end

  @tag timeout: 240_000
  test "WELL-609 actual BEAM lost acknowledgement after result commit reuses exact result and current authority" do
    fixture(fn p, r, f ->
      {a, accepted, row, right, history} = accepted_for_restart(p, r)
      assert %{status: :interrupted, cleanup: :confirmed} = restart_result(p, a, "after")
      result = prepared_result(a)
      assert_restart_result_receipt(p, a, r, accepted, row, right, history, result)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               restart_result(p, a, "retry")

      assert prepared_result(a) == result

      suspended = Ash.update!(right, %{}, action: :suspend_component, authorize?: false)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               restart_result(p, a, "denied")

      assert prepared_result(a) == result
      assert credit(p).claim_id == right.claim_id
      Ash.update!(suspended, %{}, action: :restore_component, authorize?: false)
      assert credit(p) == right

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               restart_result(p, a, "retry")

      assert prepared_result(a) == result
      assert_restart_result_receipt(p, a, r, accepted, row, right, history, result)

      assert {:ok, :withdrawn} = Temperament.withdraw_candidate(f.publisher, r.binding)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               restart_result(p, a, "denied")

      assert prepared_result(a) == result
      restrict(p, :deletion)
      assert [] == rows(Attempt, p)
      assert is_nil(prepared_result(a))
      assert cutoff(r.purchase_id) == accepted.accepted_at

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               restart_result(p, a, "denied")

      assert is_nil(prepared_result(a))
      assert cutoff(r.purchase_id) == accepted.accepted_at
      assert history == Ash.get!(AssessmentDeliveryEvidence, p.account_id, authorize?: false)
      assert history.status == :none
    end)
  end

  test "WELL-609 exact same published method and revision do not authorize another attempt" do
    fixture(fn p, r, _ ->
      assert {:ok, a} = Temperament.start_attempt(p.credentials, r)

      assert {:ok, _} =
               Temperament.save_progress(p.credentials, a.id, edit(a, 0, %{"q1" => "o1"}))

      first_right = credit(p)

      PaidFixtureBundle.with_paid_bundle(fn paid ->
        other = paid.recipient

        assert :ok =
                 SyntheticSuppression.allow_attempts(
                   proof(%{scope: :allow_attempts, subject_id: other.account_id})
                 )

        other_request = %{
          r
          | purchase_id: paid.accepted.purchase_id,
            operation_id: Ecto.UUID.generate()
        }

        assert {:ok, b} = Temperament.start_attempt(other.credentials, other_request)
        assert b.id != a.id and b.binding == a.binding and b.locale == a.locale

        assert {:ok, _} =
                 Temperament.save_progress(other.credentials, b.id, edit(b, 0, %{"q1" => "o1"}))

        second_right = credit(other)
        same = submission_request(a, 1)

        assert @denied = Temperament.submit_attempt(p.credentials, b.id, same)
        assert @denied = Temperament.submit_attempt(other.credentials, a.id, same)
        assert @denied = Temperament.recover_submission(p.credentials, b.id)
        assert @denied = Temperament.recover_submission(other.credentials, a.id)
        assert is_nil(cutoff(r.purchase_id)) and is_nil(cutoff(other_request.purchase_id))
        assert is_nil(prepared_result(a)) and is_nil(prepared_result(b))
        assert [%{accepted_at: nil, revision: 1}] = rows(Attempt, p)
        assert [%{accepted_at: nil, revision: 1}] = rows(Attempt, other)
        assert first_right == credit(p) and second_right == credit(other)

        assert {:ok, receipt} = Temperament.submit_attempt(p.credentials, a.id, same)
        assert cutoff(r.purchase_id) == receipt.accepted_at
        assert is_nil(cutoff(other_request.purchase_id))
        assert @denied = Temperament.submit_attempt(p.credentials, b.id, same)
        assert @denied = Temperament.submit_attempt(other.credentials, a.id, same)
        assert [%{accepted_at: nil, revision: 1}] = rows(Attempt, other)
        assert first_right == credit(p) and second_right == credit(other)
      end)
    end)
  end

  test "WELL-609 accepted cutoff rolls back with frozen input and does not authorize generic bypass" do
    fixture(fn p, r, f ->
      assert {:ok, a} = Temperament.start_attempt(p.credentials, r)

      assert {:ok, _} =
               Temperament.save_progress(p.credentials, a.id, edit(a, 0, %{"q1" => "o1"}))

      assert [original] = rows(Attempt, p)
      request = submission_request(a, 1)

      assert {:error, _} =
               Ash.transact(Attempt, fn ->
                 assert {:ok, receipt} = Temperament.submit_attempt(p.credentials, a.id, request)
                 assert cutoff(r.purchase_id) == receipt.accepted_at
                 send(self(), :submission_rollback_requested)
                 Ash.DataLayer.rollback(Attempt, :submission_abort)
               end)

      assert_receive :submission_rollback_requested
      assert_storage_row(p, original)
      assert is_nil(cutoff(r.purchase_id))
      assert @denied = Temperament.recover_submission(p.credentials, a.id)
      assert {:ok, _} = Temperament.submit_attempt(p.credentials, a.id, request)

      for scope <- [:hosted_refund_authorization, :ordinary_assessment_refund_authorization] do
        assert {:error, :refund_unavailable} =
                 Commerce.authorize_fixture_refund(
                   f.payer.credentials,
                   proof(refund_fields(f, scope, :assessment))
                 )
      end

      require Ash.Query
      amount_id = f.paid.payment.id

      assert [] =
               Commerce.FixtureRefund
               |> Ash.Query.filter(payment_id == ^amount_id and allocation == :assessment)
               |> Ash.read!(authorize?: false)

      tag = f.paid.tag
      refute_receive {^tag, "POST", "/refund", _, _}

      sibling = ordinary_refund(f, :hosted_refund_authorization, :plan)

      assert {:ok, %{claim_id: claim}} =
               Commerce.dispatch_fixture_refund(f.payer.credentials, sibling.id)

      assert claim
      assert cutoff(r.purchase_id)
    end)
  end

  test "WELL-609 approved unused-assessment staff obligation cannot bypass accepted cutoff" do
    P813HoldFixture.with_fixture(fn finance ->
      paid_attempt(3600, fn p, r, f ->
        assert {:ok, a} = Temperament.start_attempt(p.credentials, r)

        assert {:ok, _} =
                 Temperament.save_progress(p.credentials, a.id, edit(a, 0, %{"q1" => "o1"}))

        apply_refund = approved_refund(finance, f.paid)

        assert {:ok, receipt} =
                 Temperament.submit_attempt(p.credentials, a.id, submission_request(a, 1))

        assert {:error, :commercial_correction_unavailable} = apply_refund.()
        assert cutoff(r.purchase_id) == receipt.accepted_at
        require Ash.Query
        payment_id = f.paid.payment.id

        assert [] =
                 Commerce.FixtureRefund
                 |> Ash.Query.filter(payment_id == ^payment_id and allocation == :assessment)
                 |> Ash.read!(authorize?: false)

        assert {:ok, %{state: :result_prepared}} =
                 Temperament.recover_submission(p.credentials, a.id)
      end)
    end)
  end

  for winner <- [:submit, :ordinary] do
    @ordinary_winner winner
    test "WELL-609 independent original purchase commitment #{@ordinary_winner} wins DEC-331" do
      fixture(fn p, r, f ->
        refund = ordinary_refund(f)
        assert {:ok, a} = Temperament.start_attempt(p.credentials, r)

        assert {:ok, _} =
                 Temperament.save_progress(p.credentials, a.id, edit(a, 0, %{"q1" => "o1"}))

        request = submission_request(a, 1)
        submit = fn -> Temperament.submit_attempt(p.credentials, a.id, request) end
        dispatch = fn -> Commerce.dispatch_fixture_refund(f.payer.credentials, refund.id) end

        case @ordinary_winner do
          :submit ->
            assert {{:ok, receipt}, {:error, :refund_unavailable}} = contend(submit, dispatch)
            assert cutoff(r.purchase_id) == receipt.accepted_at

            assert %{claim_id: nil} =
                     Ash.get!(Commerce.FixtureRefund, refund.id, authorize?: false)

          :ordinary ->
            assert {{:ok, %{claim_id: claim}}, @denied} =
                     contend_at_commit(ordinary_claim_holder(dispatch), submit)

            assert claim
            assert is_nil(cutoff(r.purchase_id))
            assert [%{accepted_at: nil}] = rows(Attempt, p)
            assert @denied = Temperament.recover_submission(p.credentials, a.id)
        end
      end)
    end
  end

  defp ordinary_claim_holder(dispatch) do
    fn barrier ->
      key = make_ref()
      event = [:new_you, :commerce, :fixture_refund, :checkpoint]

      :ok =
        :telemetry.attach(key, event, &__MODULE__.ordinary_claim_checkpoint/4, {self(), barrier})

      try do
        dispatch.()
      after
        :telemetry.detach(key)
      end
    end
  end

  def ordinary_claim_checkpoint(_, _, %{stage: :claim_written}, {owner, barrier})
      when owner == self(),
      do: barrier.()

  def ordinary_claim_checkpoint(_, _, _, _), do: :ok

  for winner <- [:submit, :edit, :expire, :submit_before_expiry] do
    @submission_race winner
    test "WELL-609 independent actual owner submission ordering #{@submission_race}" do
      fixture(fn p, r, _ ->
        assert {:ok, a} = Temperament.start_attempt(p.credentials, r)

        assert {:ok, _} =
                 Temperament.save_progress(p.credentials, a.id, edit(a, 0, %{"q1" => "o1"}))

        request = submission_request(a, 1)
        submit = fn -> Temperament.submit_attempt(p.credentials, a.id, request) end

        save = fn ->
          Temperament.save_progress(p.credentials, a.id, edit(a, 1, %{"q1" => "o2"}))
        end

        expire = fn ->
          Process.put({Temperament.Attempts, :clock}, a.deadline)
          Temperament.Attempts.expire(a.id)
        end

        timely_submit = fn ->
          Process.put({Temperament.Attempts, :clock}, DateTime.add(a.deadline, -1, :microsecond))
          submit.()
        end

        case @submission_race do
          :submit ->
            assert {{:ok, receipt}, @denied} = contend(submit, save)
            assert cutoff(r.purchase_id) == receipt.accepted_at
            assert [%{answers: %{"q1" => "o1"}, frozen_revision: 1}] = rows(Attempt, p)

          :edit ->
            assert {{:ok, _}, @denied} = contend(save, submit)
            assert is_nil(cutoff(r.purchase_id))
            assert [%{answers: %{"q1" => "o2"}, revision: 2, accepted_at: nil}] = rows(Attempt, p)

          :expire ->
            assert {{:ok, :expired}, @denied} = contend(expire, timely_submit)
            assert is_nil(cutoff(r.purchase_id))
            assert [%{state: :expired, accepted_at: nil}] = rows(Attempt, p)

          :submit_before_expiry ->
            assert {{:ok, receipt}, @denied} = contend(timely_submit, expire)
            assert cutoff(r.purchase_id) == receipt.accepted_at
            assert [%{state: :active, accepted_at: accepted}] = rows(Attempt, p)
            assert accepted == receipt.accepted_at
        end
      end)
    end
  end

  alias NewYou.Content.{AssessmentInterpretationPackage, AssessmentInterpretations}
  alias NewYou.Temperament.AssessmentReport

  defp interpretation_authority(f, r, id, package) do
    candidate = Ash.get!(NewYou.Temperament.Candidate, r.binding.id, authorize?: false)

    assert {:ok, %{method_pin: pin}} =
             NewYou.Temperament.CandidatePackage.scoring_method(
               candidate.subject,
               candidate.author_id
             )

    authorities =
      for scope <- [:author, :methodology, :content, :en, :af, :editorial, :publish], into: %{} do
        access =
          case scope do
            :author -> f.writer
            :publish -> f.publisher
            other -> Map.fetch!(f, other)
          end

        grant = Ash.get!(NewYou.Identity.IdentityGrant, access.grant_id, authorize?: false)

        {Atom.to_string(scope),
         %{
           "actor_id" => grant.subject_account_id,
           "author_id" => grant.target_account_id,
           "grant_id" => grant.id,
           "grant_version" => grant.version,
           "scope" => Atom.to_string(scope)
         }}
      end

    %{
      scope: :assessment_interpretation_initial,
      candidate_id: candidate.id,
      candidate_version: candidate.version,
      candidate_digest: candidate.digest,
      method_pin: pin,
      interpretation_id: id,
      interpretation_version: package["version"],
      interpretation_digest: AssessmentInterpretationPackage.digest(package),
      authorities: authorities,
      locale_digests: %{"en" => package["en"]["digest"], "af" => package["af"]["digest"]}
    }
  end

  defp create_interpretation(f, r) do
    package = AssessmentInterpretationPackage.neutral()
    id = Ecto.UUID.generate()
    fields = interpretation_authority(f, r, id, package)
    assert @denied = AssessmentInterpretations.create(f.writer, r.binding.id, package, id)

    assert @denied =
             AssessmentInterpretations.create(
               f.writer,
               r.binding.id,
               package,
               id,
               proof(%{fields | scope: :assessment_author})
             )

    assert @denied =
             AssessmentInterpretations.create(
               f.writer,
               r.binding.id,
               package,
               id,
               proof(put_in(fields.locale_digests["af"], String.duplicate("b", 64)))
             )

    assert {:ok, item} =
             AssessmentInterpretations.create(f.writer, r.binding.id, package, id, proof(fields))

    assert {:ok, ^item} =
             AssessmentInterpretations.create(f.writer, r.binding.id, package, id, proof(fields))

    second_id = Ecto.UUID.generate()

    assert @denied =
             AssessmentInterpretations.create(
               f.writer,
               r.binding.id,
               package,
               second_id,
               proof(interpretation_authority(f, r, second_id, package))
             )

    assert @denied =
             AssessmentInterpretations.create(
               f.writer,
               r.binding.id,
               put_in(package["en"]["language_version"], "bad"),
               id,
               proof(fields)
             )

    assert @denied =
             AssessmentInterpretations.review(
               f.writer,
               :content,
               item.id,
               item.digest,
               Ecto.UUID.generate()
             )

    # Same reviewer and grant, old exact questionnaire UUID must not borrow
    # that existing review/approval Audit evidence into interpretation.
    original_id = r.binding.reviews["methodology"]

    assert @denied =
             AssessmentInterpretations.review(
               f.methodology,
               :methodology,
               item.id,
               item.digest,
               original_id
             )

    assert is_nil(
             Ash.get!(NewYou.Content.AssessmentInterpretationReview, original_id,
               authorize?: false,
               error?: false
             )
           )

    item
  end

  defp interpretation_review(f, r) do
    item = create_interpretation(f, r)

    reviews =
      for scope <- [:methodology, :content, :en, :af, :editorial], into: %{} do
        request = Ecto.UUID.generate()

        assert {:ok, %{id: ^request}} =
                 AssessmentInterpretations.review(
                   Map.fetch!(f, scope),
                   scope,
                   item.id,
                   item.digest,
                   request
                 )

        {Atom.to_string(scope), request}
      end

    {item, reviews}
  end

  defp approve_interpretation(f, item, reviews) do
    for scope <- [:methodology, :content, :en, :af, :editorial] do
      assert {:ok, _} =
               AssessmentInterpretations.approve(
                 Map.fetch!(f, scope),
                 scope,
                 reviews[Atom.to_string(scope)],
                 item.digest
               )
    end

    assert {:ok, ^item} =
             AssessmentInterpretations.publish(f.publisher, item.id, item.digest, reviews)

    item
  end

  defp complete_result(p, request) do
    assert {:ok, a} = Temperament.start_attempt(p.credentials, request)
    assert {:ok, _} = Temperament.save_progress(p.credentials, a.id, edit(a, 0, %{"q1" => "o1"}))
    assert {:ok, _} = Temperament.submit_attempt(p.credentials, a.id, submission_request(a, 1))
    assert {:ok, %{state: :result_prepared}} = Temperament.recover_submission(p.credentials, a.id)
    a
  end

  defp stored_report(result_id) do
    require Ash.Query

    AssessmentReport
    |> Ash.Query.filter(result_id == ^result_id)
    |> Ash.read_one!(authorize?: false)
  end

  for locale <- ["en", "af"] do
    @report_locale locale
    test "WELL-613 separate exact interpretation approvals and immutable complete #{@report_locale} report" do
      fixture(fn p, original, f ->
        r = %{original | locale: @report_locale}
        a = complete_result(p, r)
        result = prepared_result(a)
        original_right = credit(p)
        original_history = Ash.get!(AssessmentDeliveryEvidence, p.account_id, authorize?: false)
        assert @denied = Temperament.recover_report(p.credentials, a.id)
        assert is_nil(stored_report(result.id))

        {item, reviews} = interpretation_review(f, r)

        assert @denied =
                 AssessmentInterpretations.publish(
                   f.publisher,
                   item.id,
                   item.digest,
                   r.binding.reviews
                 )

        assert @denied =
                 AssessmentInterpretations.publish(f.publisher, item.id, item.digest, reviews)

        assert @denied = AssessmentInterpretations.approve(f.en, :af, reviews["af"], item.digest)

        assert @denied =
                 AssessmentInterpretations.approve(
                   f.en,
                   :en,
                   reviews["en"],
                   String.duplicate("c", 64)
                 )

        approve_interpretation(f, item, reviews)

        assert {:ok, ^item} =
                 AssessmentInterpretations.publish(f.publisher, item.id, item.digest, reviews)

        assert @denied = Temperament.recover_report(f.payer.credentials, a.id)

        assert {:error, _} =
                 Ash.transact(Attempt, fn ->
                   assert {:ok, %{state: :report_prepared}} =
                            Temperament.recover_report(p.credentials, a.id)

                   assert stored_report(result.id)
                   send(self(), :report_rollback_requested)
                   Ash.DataLayer.rollback(Attempt, :report_abort)
                 end)

        assert_receive :report_rollback_requested
        assert is_nil(stored_report(result.id))
        assert prepared_result(a).id == result.id
        assert {:ok, receipt} = Temperament.recover_report(p.credentials, a.id)
        report = stored_report(result.id)
        assert receipt == %{state: :report_prepared, id: a.id, report_ref: report.id}
        assert report.result_id == result.id and report.interpretation_id == item.id

        assert report.interpretation_digest == item.digest and
                 report.source_digest == result.source_digest

        source = AssessmentInterpretationPackage.neutral()[@report_locale]

        assert report.locale == @report_locale and
                 report.language_version == source["language_version"]

        assert report.language_digest == source["digest"] and
                 report.generated_on == Date.utc_today()

        assert map_size(report.sections) == 12
        assert report.sections["primary_temperament"] == %{"state" => "resolved", "axis" => "a"}
        assert report.sections["secondary_temperament"] == %{"state" => "unresolved"}
        assert report.sections["exact_score_breakdown"] == result.projection

        for {name, section} <- source["sections"] do
          materialized = report.sections[name]
          assert materialized["text"] == section["text"]
          assert materialized["reference"]["digest"] == section["digest"]
          assert materialized["reference"]["locale"] == @report_locale
          assert materialized["reference"]["interpretation_content_version"] == item.id <> "/1"
        end

        report_id = Ecto.UUID.dump!(report.id)
        result_id = Ecto.UUID.dump!(result.id)

        sql_rejected("UPDATE temperament_assessment_reports SET sections=sections WHERE id=$1", [
          report_id
        ])

        sql_rejected(
          """
            INSERT INTO temperament_assessment_reports
            (result_id,interpretation_id,interpretation_digest,language_version,language_digest,source_digest,locale,generated_on,sections)
            SELECT result_id,interpretation_id,interpretation_digest,language_version,language_digest,source_digest,locale,generated_on,
              jsonb_set(sections,'{strengths,text}','"bad"')
            FROM temperament_assessment_reports WHERE result_id=$1
          """,
          [result_id]
        )

        task =
          P805.independent_fixture_task(fn -> Temperament.recover_report(p.credentials, a.id) end)

        assert {:ok, ^receipt} = Task.await(task)
        assert stored_report(result.id).sections == report.sections
        assert stored_report(result.id).generated_on == report.generated_on
        assert original_right == credit(p)

        assert original_history ==
                 Ash.get!(AssessmentDeliveryEvidence, p.account_id, authorize?: false)

        assert {:error, :temperament_scope_unavailable} =
                 Temperament.review_identity_reconciliation(p.account_id, f.payer.account_id)

        Ash.get!(NewYou.Identity.IdentityGrant, f.en.grant_id, authorize?: false)
        |> Ash.update!(%{actor_id: f.signer.id, reason_code: :security_review},
          action: :revoke,
          authorize?: false
        )

        assert @denied = Temperament.recover_report(p.credentials, a.id)
        assert stored_report(result.id).id == report.id

        assert {:error, :content_scope_unavailable} =
                 NewYou.Content.review_identity_reconciliation(f.author.id, f.signer.id)

        restrict(p, :deletion)
        assert is_nil(stored_report(result.id)) and is_nil(prepared_result(a))
        assert @denied = Temperament.recover_report(p.credentials, a.id)
        assert cutoff(r.purchase_id)
        assert original_right == credit(p)
      end)
    end
  end

  # Real isolated fresh BEAM cuts reuse the existing process-group harness.
  # Only signed synthetic fixture credentials cross stdin, never report text.
  defp restart_report(p, a, cut) do
    {program, args} =
      NewYou.Proof.FreshMix.command([
        "run",
        "--no-compile",
        "test/proof/well613_report_restart.exs"
      ])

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

  defp approved_report_source(p, r, f) do
    a = complete_result(p, r)
    result = prepared_result(a)
    {item, reviews} = interpretation_review(f, r)
    approve_interpretation(f, item, reviews)
    assert is_nil(stored_report(result.id))

    {a, result, item, Ash.get!(Attempt, a.id, authorize?: false), cutoff(r.purchase_id),
     credit(p), Ash.get!(AssessmentDeliveryEvidence, p.account_id, authorize?: false)}
  end

  defp assert_report_restart_receipt(p, r, {a, result, item, row, accepted_at, right, history}) do
    report = stored_report(result.id)
    assert report.result_id == result.id and report.interpretation_id == item.id

    assert report.interpretation_digest == item.digest and
             report.source_digest == result.source_digest

    source = AssessmentInterpretationPackage.neutral()[r.locale]
    assert report.locale == r.locale and report.language_version == source["language_version"]
    assert report.language_digest == source["digest"]
    assert report.generated_on == Date.utc_today()
    assert map_size(report.sections) == 12
    assert report.sections["primary_temperament"] == %{"state" => "resolved", "axis" => "a"}
    assert report.sections["secondary_temperament"] == %{"state" => "unresolved"}
    assert report.sections["exact_score_breakdown"] == result.projection

    for {name, section} <- source["sections"] do
      materialized = report.sections[name]
      assert materialized["text"] == section["text"]
      assert materialized["reference"]["digest"] == section["digest"]
      assert materialized["reference"]["locale"] == r.locale
      assert materialized["reference"]["interpretation_content_version"] == item.id <> "/1"
    end

    assert prepared_result(a) == result
    assert storage_fields(Ash.get!(Attempt, a.id, authorize?: false)) == storage_fields(row)
    assert cutoff(r.purchase_id) == accepted_at
    assert credit(p) == right
    assert history.status == :none
    assert history == Ash.get!(AssessmentDeliveryEvidence, p.account_id, authorize?: false)
    report
  end

  @tag timeout: 180_000
  test "WELL-613 actual BEAM loss before report commit preserves exact prepared result and fresh recovery" do
    fixture(fn p, r, f ->
      {a, result, _item, row, accepted_at, right, history} =
        context = approved_report_source(p, r, f)

      assert %{status: :interrupted, cleanup: :confirmed} = restart_report(p, a, "before")
      assert is_nil(stored_report(result.id))
      assert prepared_result(a) == result
      assert storage_fields(Ash.get!(Attempt, a.id, authorize?: false)) == storage_fields(row)
      assert cutoff(r.purchase_id) == accepted_at and credit(p) == right
      assert history == Ash.get!(AssessmentDeliveryEvidence, p.account_id, authorize?: false)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               restart_report(p, a, "retry")

      report =
        assert_report_restart_receipt(p, r, context)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               restart_report(p, a, "retry")

      assert stored_report(result.id) == report
    end)
  end

  @tag timeout: 240_000
  test "WELL-613 actual BEAM lost acknowledgement after report commit reuses exact immutable report and current authority" do
    fixture(fn p, original, f ->
      r = %{original | locale: "af"}

      {a, result, item, _row, accepted_at, right, history} =
        context = approved_report_source(p, r, f)

      assert %{status: :interrupted, cleanup: :confirmed} = restart_report(p, a, "after")

      report =
        assert_report_restart_receipt(p, r, context)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               restart_report(p, a, "retry")

      assert stored_report(result.id) == report

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               restart_report(f.payer, a, "denied")

      assert {:ok, :withdrawn} =
               AssessmentInterpretations.withdraw(f.publisher, item.id, item.digest)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               restart_report(p, a, "denied")

      assert stored_report(result.id) == report and prepared_result(a) == result
      assert cutoff(r.purchase_id) == accepted_at and credit(p) == right
      assert history == Ash.get!(AssessmentDeliveryEvidence, p.account_id, authorize?: false)

      restrict(p, :deletion)
      assert is_nil(stored_report(result.id)) and is_nil(prepared_result(a))
      assert [] = rows(Attempt, p)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               restart_report(p, a, "denied")

      assert is_nil(stored_report(result.id)) and is_nil(prepared_result(a))
      assert cutoff(r.purchase_id) == accepted_at and credit(p) == right
      assert history == Ash.get!(AssessmentDeliveryEvidence, p.account_id, authorize?: false)
    end)
  end

  for winner <- [:report, :withdraw, :duplicate] do
    @report_winner winner
    test "WELL-613 real independent owner report preparation #{@report_winner} ordering" do
      fixture(fn p, r, f ->
        a = complete_result(p, r)
        result = prepared_result(a)
        {item, reviews} = interpretation_review(f, r)
        approve_interpretation(f, item, reviews)
        report = fn -> Temperament.recover_report(p.credentials, a.id) end
        withdraw = fn -> AssessmentInterpretations.withdraw(f.publisher, item.id, item.digest) end

        case @report_winner do
          :report ->
            assert {{:ok, response}, {:ok, :withdrawn}} = contend(report, withdraw)
            assert stored_report(result.id).id == response.report_ref
            assert @denied = report.()

          :withdraw ->
            assert {{:ok, :withdrawn}, @denied} = contend(withdraw, report)
            assert is_nil(stored_report(result.id))

          :duplicate ->
            assert {{:ok, receipt}, {:ok, receipt2}} = contend(report, report)
            assert receipt == receipt2 and stored_report(result.id).id == receipt.report_ref
        end

        assert prepared_result(a).id == result.id
        assert cutoff(r.purchase_id)
      end)
    end
  end

  for winner <- [:interpretation, :questionnaire] do
    @audit_owner_winner winner
    test "WELL-613 cross-owner Audit UUID #{@audit_owner_winner} wins atomically" do
      fixture(fn _p, r, f ->
        item = create_interpretation(f, r)
        successor = package(2)
        assert {:ok, c2} = Temperament.create_candidate(f.writer, successor, Ecto.UUID.generate())
        request = Ecto.UUID.generate()

        interpretation = fn ->
          AssessmentInterpretations.review(
            f.methodology,
            :methodology,
            item.id,
            item.digest,
            request
          )
        end

        questionnaire = fn ->
          Temperament.review_candidate(f.methodology, c2.id, successor, request)
        end

        case @audit_owner_winner do
          :interpretation ->
            assert {{:ok, _}, @denied} =
                     contend_at_commit(candidate_event_holder(interpretation), questionnaire)

            assert is_nil(
                     Ash.get!(NewYou.Temperament.CandidateReview, request,
                       authorize?: false,
                       error?: false
                     )
                   )

          :questionnaire ->
            assert {{:ok, _}, @denied} =
                     contend_at_commit(candidate_event_holder(questionnaire), interpretation)

            assert is_nil(
                     Ash.get!(NewYou.Content.AssessmentInterpretationReview, request,
                       authorize?: false,
                       error?: false
                     )
                   )
        end

        require Ash.Query

        assert [_] =
                 NewYou.Audit.CandidateEvent
                 |> Ash.Query.filter(review_id == ^request)
                 |> Ash.read!(authorize?: false)
      end)
    end
  end

  defp candidate_event_holder(action) do
    fn barrier ->
      key = make_ref()
      event = [:new_you, :audit, :candidate_event, :checkpoint]

      :ok =
        :telemetry.attach(key, event, &__MODULE__.candidate_event_checkpoint/4, {self(), barrier})

      try do
        action.()
      after
        :telemetry.detach(key)
      end
    end
  end

  def candidate_event_checkpoint(_, _, %{stage: :reviewed}, {owner, barrier})
      when owner == self(), do: barrier.()

  def candidate_event_checkpoint(_, _, _, _), do: :ok

  alias NewYou.Temperament.{AssessmentAvailability, AssessmentDeliveryHistory}

  defp delivery_proof(p, a, result, report, operation) do
    row = Ash.get!(Attempt, a.id, authorize?: false)
    right = Ash.get!(PlanRight, row.right_id, authorize?: false)

    proof(%{
      scope: :assessment_native_delivery_initial,
      retention_class: :synthetic_minimum_history,
      recipient_id: p.account_id,
      purchase_id: right.purchase_id,
      right_id: right.id,
      claim_id: right.claim_id,
      attempt_id: a.id,
      result_id: result.id,
      report_id: report.id,
      operation_id: operation,
      source_digest: result.source_digest,
      method_digest: result.method_digest,
      interpretation_digest: report.interpretation_digest,
      language_digest: report.language_digest
    })
  end

  defp prepare_native_delivery(p, r, f) do
    a = complete_result(p, r)
    result = prepared_result(a)
    {item, reviews} = interpretation_review(f, r)
    approve_interpretation(f, item, reviews)
    assert {:ok, %{state: :report_prepared}} = Temperament.recover_report(p.credentials, a.id)
    report = stored_report(result.id)
    operation = Ecto.UUID.generate()
    {a, result, report, operation, delivery_proof(p, a, result, report, operation)}
  end

  defp actual_history(recipient) do
    require Ash.Query

    AssessmentDeliveryHistory
    |> Ash.Query.filter(recipient_id == ^recipient)
    |> Ash.read!(authorize?: false)
  end

  defp latest_history(recipient) do
    case Ash.transact(Attempt, fn -> Temperament.latest_paid_assessment_delivery(recipient) end) do
      {:ok, {:ok, history}} -> history
      {:ok, error} -> error
      error -> error
    end
  end

  defp annual_eligibility(recipient, clock) do
    Process.put({Commerce.AssessmentAdmissions, :clock}, clock)

    try do
      Ash.transact(Commerce.Purchase, fn -> Commerce.AssessmentAdmissions.eligible?(recipient) end)
    after
      Process.delete({Commerce.AssessmentAdmissions, :clock})
    end
  end

  test "WELL-617 actual complete native delivery consumes exact original held claim once, with current read and annual history" do
    fixture(fn p, r, f ->
      {a, result, report, operation, authority} = prepare_native_delivery(p, r, f)
      held = credit(p)
      plan = Enum.find(rows(PlanRight, p), &(&1.component == :plan))
      assert held.state == :held_unconsumed and is_nil(held.consumed_delivery_id)
      # Report preparation does not imply availability: the existing neutral
      # browser owner may report only committed accepted-pending while held.
      assert {:ok, %{state: :accepted_pending}} =
               Temperament.participant_pending(p.credentials, a.locale, :home)

      assert {:ok, %{state: :accepted_pending, id: pending_id}} =
               Temperament.participant_pending(p.credentials, a.locale, {:screen, a.id})

      assert pending_id == a.id
      assert @denied = Temperament.participant_review(p.credentials, a.locale, a.id, 1)
      assert @denied = Temperament.participant_pending(f.payer.credentials, a.locale, :home)
      assert [] == actual_history(p.account_id)
      assert latest_history(p.account_id) == :none
      assert @denied = Temperament.read_delivered_report(p.credentials, Ecto.UUID.generate())
      assert @denied = Temperament.deliver_report(p.credentials, a.id, operation, nil)

      assert @denied =
               Temperament.deliver_report(
                 p.credentials,
                 a.id,
                 operation,
                 proof(%{authority.fields | retention_class: :unknown})
               )

      assert @denied = Temperament.deliver_report(f.payer.credentials, a.id, operation, authority)

      assert {:error, _} =
               Ash.transact(PlanRight, fn ->
                 Entitlements.consume_assessment_locked(held, Ecto.UUID.generate())
               end)

      assert held == credit(p) and actual_history(p.account_id) == []

      P805.with_rejected_insert("temperament_assessment_delivery_history", fn reached? ->
        assert @denied = Temperament.deliver_report(p.credentials, a.id, operation, authority)
        assert reached?.()
      end)

      assert held == credit(p) and [] == actual_history(p.account_id)

      P805.with_rejected_attempt_update(:deliver, fn reached? ->
        assert @denied = Temperament.deliver_report(p.credentials, a.id, operation, authority)
        assert reached?.()
      end)

      assert held == credit(p) and [] == actual_history(p.account_id)
      assert [%{state: :active, delivery_id: nil}] = rows(Attempt, p)

      assert {:error, _} =
               Ash.transact(Attempt, fn ->
                 assert {:ok, %{state: :delivered, delivery_ref: id}} =
                          Temperament.deliver_report(p.credentials, a.id, operation, authority)

                 assert credit(p).consumed_delivery_id == id
                 assert [%{state: :delivered, delivery_id: ^id}] = rows(Attempt, p)
                 assert [%{id: ^id}] = actual_history(p.account_id)
                 assert @denied = Temperament.read_delivered_report(p.credentials, id)
                 send(self(), :delivery_rollback_requested)
                 Ash.DataLayer.rollback(Attempt, :delivery_abort)
               end)

      assert_receive :delivery_rollback_requested
      assert held == credit(p) and [] == actual_history(p.account_id)
      assert [%{state: :active, delivery_id: nil}] = rows(Attempt, p)
      require Ash.Query

      assert [] ==
               AssessmentAvailability
               |> Ash.Query.filter(attempt_id == ^a.id)
               |> Ash.read!(authorize?: false)

      assert {:ok, receipt} =
               Temperament.deliver_report(p.credentials, a.id, operation, authority)

      id = receipt.delivery_ref
      at = receipt.successful_at
      consumed = credit(p)

      assert consumed.id == held.id and consumed.claim_id == held.claim_id and
               consumed.state == :consumed

      assert consumed.consumed_delivery_id == id and consumed.consumed_at == at
      # Once truly consumed, generic pending/review must not misrepresent
      # actual committed report availability or reopen the accepted attempt.
      assert @denied = Temperament.participant_pending(p.credentials, a.locale, :home)

      assert @denied =
               Temperament.participant_pending(p.credentials, a.locale, {:screen, a.id})

      assert @denied = Temperament.participant_review(p.credentials, a.locale, a.id, 1)

      assert [%{id: ^id, successful_at: ^at, right_id: right_id}] = actual_history(p.account_id)
      assert right_id == held.id
      assert [%{state: :delivered, delivery_id: ^id, answers: %{"q1" => "o1"}}] = rows(Attempt, p)

      assert {:ok, ^receipt} =
               Temperament.deliver_report(p.credentials, a.id, operation, authority)

      assert @denied =
               Temperament.deliver_report(p.credentials, a.id, Ecto.UUID.generate(), authority)

      assert @denied = Temperament.read_delivered_report(f.payer.credentials, id)
      assert {:ok, read} = Temperament.read_delivered_report(p.credentials, id)

      assert read.sections == report.sections and read.report_ref == report.id and
               read.successful_at == at

      independent =
        P805.independent_fixture_task(fn ->
          Temperament.read_delivered_report(p.credentials, id)
        end)

      assert {:ok, ^read} = Task.await(independent)
      assert @denied = Temperament.submit_attempt(p.credentials, a.id, submission_request(a, 1))
      assert @denied = Temperament.recover_submission(p.credentials, a.id)
      assert @denied = Temperament.recover_report(p.credentials, a.id)
      assert @denied = Temperament.Attempts.expire(a.id)

      assert {:error, _} =
               Ash.transact(PlanRight, fn ->
                 Entitlements.release_assessment(held.id, held.claim_id)
               end)

      assert consumed == credit(p) and plan in rows(PlanRight, p)

      assert %{delivered_at: ^at, anniversary: anniversary} = latest_history(p.account_id)

      assert {:ok, {:denied, :annual_interval}} =
               annual_eligibility(p.account_id, DateTime.add(anniversary, -1, :microsecond))

      assert {:ok, :ok} = annual_eligibility(p.account_id, anniversary)

      assert {:ok, :ok} =
               annual_eligibility(p.account_id, DateTime.add(anniversary, 1, :microsecond))

      assert {:error, _} =
               Ash.transact(Attempt, fn ->
                 NewYou.Repo.query!(
                   "DELETE FROM temperament_assessment_delivery_history WHERE id=$1",
                   [Ecto.UUID.dump!(id)]
                 )

                 assert {:error, :delivery_evidence_unavailable} =
                          Temperament.latest_paid_assessment_delivery(p.account_id)

                 Ash.DataLayer.rollback(Attempt, :restore_history)
               end)

      assert %{delivered_at: ^at} = latest_history(p.account_id)

      sql_rejected("UPDATE entitlements_plan_rights SET state='held_unconsumed' WHERE id=$1", [
        Ecto.UUID.dump!(held.id)
      ])

      sql_rejected(
        "UPDATE temperament_attempts SET delivery_id=NULL,state='active' WHERE id=$1",
        [Ecto.UUID.dump!(a.id)]
      )

      sql_rejected(
        "UPDATE temperament_assessment_delivery_history SET successful_at=successful_at+interval '1 day' WHERE id=$1",
        [Ecto.UUID.dump!(id)]
      )

      restrict(p, :deletion)
      assert [] == rows(Attempt, p)
      assert is_nil(stored_report(result.id)) and is_nil(prepared_result(a))
      assert is_nil(Ash.get!(AssessmentAvailability, id, authorize?: false, error?: false))
      assert [%{id: ^id, successful_at: ^at}] = actual_history(p.account_id)
      assert %{delivered_at: ^at, anniversary: ^anniversary} = latest_history(p.account_id)
      assert consumed == credit(p)
      assert @denied = Temperament.read_delivered_report(p.credentials, id)

      assert {:error, :temperament_scope_unavailable} =
               Temperament.review_identity_reconciliation(p.account_id, f.payer.account_id)
    end)
  end

  @tag timeout: 300_000
  test "WELL-617 actual BEAM loss before delivery commit rolls back availability consumption and history" do
    fixture(fn p, r, f ->
      context = native_delivery_restart_context(p, r, f)

      assert %{status: :interrupted, cleanup: :confirmed, checkpoint?: true} =
               native_delivery_restart(context, "before")

      assert_native_delivery_pending(context)

      # The first qualifying recovery itself runs in a physically fresh BEAM,
      # not in the parent process; only its fixed completion marker crosses.
      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               native_delivery_restart(context, "recover")

      assert [availability] = native_delivery_availabilities(context.a)
      delivered = native_delivery_committed(context, availability.id)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               native_delivery_restart(context, "retry", availability.id)

      assert native_delivery_committed(context, availability.id) == delivered
    end)
  end

  @tag timeout: 420_000
  test "WELL-617 actual BEAM lost ACK after delivery commit retains exact consumption and current authority" do
    with_dispute_delivery(fn p, r, f ->
      context = native_delivery_restart_context(p, %{r | locale: "af"}, f)

      assert %{status: :interrupted, cleanup: :confirmed, checkpoint?: true} =
               native_delivery_restart(context, "after")

      [availability] = native_delivery_availabilities(context.a)
      id = availability.id
      committed = native_delivery_committed(context, id)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               native_delivery_restart(context, "retry", id)

      assert native_delivery_committed(context, id) == committed

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               native_delivery_restart(%{context | p: Offers.verified_party()}, "denied", id)

      assert native_delivery_committed(context, id) == committed

      payment = Ash.get!(Commerce.VerifiedPayment, context.held.payment_id, authorize?: false)
      provider_id = Offers.large_provider_id()

      assert {:ok, dispute} =
               Commerce.PaystackDisputeReconciliation.admit_known(payment.id, provider_id)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               native_delivery_restart(context, "denied", id)

      assert_native_delivery_retained(context, committed)
      assert native_delivery_availabilities(context.a) == [committed.availability]
      qualify_delivery_dispute(dispute, payment, provider_id, :restored)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               native_delivery_restart(context, "retry", id)

      assert native_delivery_committed(context, id) == committed

      # Public report retrieval remains committed-only even for an immutable
      # historic delivery: no projection from an enclosing transaction.
      assert {:ok, :checked} =
               Ash.transact(Attempt, fn ->
                 assert @denied = Temperament.read_delivered_report(p.credentials, id)
                 :checked
               end)

      assert native_delivery_committed(context, id) == committed

      assert {:ok, :withdrawn} = Temperament.withdraw_candidate(f.publisher, r.binding)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               native_delivery_restart(context, "denied", id)

      assert_native_delivery_retained(context, committed)
      assert native_delivery_availabilities(context.a) == [committed.availability]
      assert stored_report(context.result.id) == context.report

      restrict(p, :deletion)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               native_delivery_restart(context, "denied", id)

      assert rows(Attempt, p) == []
      assert native_delivery_availabilities(context.a) == []
      assert is_nil(stored_report(context.result.id)) and is_nil(prepared_result(context.a))
      assert_native_delivery_retained(context, committed)
    end)
  end

  defp native_delivery_restart_context(p, r, f) do
    {a, result, report, operation, authority} = prepare_native_delivery(p, r, f)
    held = credit(p)
    assert held.state == :held_unconsumed and is_nil(held.consumed_delivery_id)
    assert [row] = rows(Attempt, p)
    assert not is_nil(row.accepted_at) and row.claim_id == held.claim_id
    assert cutoff(row.purchase_id) == row.accepted_at
    assert native_delivery_availabilities(a) == [] and actual_history(p.account_id) == []
    assert latest_history(p.account_id) == :none

    %{
      p: p,
      a: a,
      row: row,
      result: result,
      report: report,
      operation: operation,
      authority: authority,
      held: held,
      other_rights: Enum.reject(rows(PlanRight, p), &(&1.component == :assessment))
    }
  end

  defp native_delivery_restart(context, cut, delivery \\ nil) do
    {program, args} =
      NewYou.Proof.FreshMix.command([
        "run",
        "--no-compile",
        "test/proof/well617_delivery_restart.exs"
      ])

    payload =
      Jason.encode!(%{
        id: context.a.id,
        operation: context.operation,
        cut: cut,
        credentials: context.p.credentials,
        delivery_ref: delivery,
        fixture_key:
          Base.encode64(Application.fetch_env!(:new_you, :identity_token_signing_secret)),
        authority: %{
          fields: context.authority.fields,
          signature: Base.encode64(context.authority.signature)
        }
      })

    assert byte_size(payload) < 16_384
    NewYou.Proof.P815Port.run(program, args, payload, 60_000)
  end

  defp native_delivery_availabilities(a) do
    require Ash.Query

    AssessmentAvailability
    |> Ash.Query.filter(attempt_id == ^a.id)
    |> Ash.read!(authorize?: false)
  end

  defp assert_native_delivery_pending(context) do
    assert rows(Attempt, context.p) == [context.row]
    assert credit(context.p) == context.held

    assert Enum.reject(rows(PlanRight, context.p), &(&1.component == :assessment)) ==
             context.other_rights

    assert native_delivery_availabilities(context.a) == []
    assert actual_history(context.p.account_id) == []
    assert latest_history(context.p.account_id) == :none
    assert cutoff(context.row.purchase_id) == context.row.accepted_at
    assert prepared_result(context.a) == context.result
    assert stored_report(context.result.id) == context.report
  end

  defp native_delivery_committed(context, id) do
    assert [availability] = native_delivery_availabilities(context.a)
    assert [history] = actual_history(context.p.account_id)
    assert [row] = rows(Attempt, context.p)
    right = credit(context.p)
    assert_native_availability(context, id, availability, history)
    assert_native_consumption(context, id, row, right, history)
    assert_native_original_result(context, history)
    projection = native_delivery_projection(context, id, history)

    %{
      availability: availability,
      history: history,
      row: row,
      right: right,
      latest: latest_history(context.p.account_id),
      projection: projection
    }
  end

  defp assert_native_availability(context, id, availability, history) do
    assert availability.id == id and availability.report_id == context.report.id
    assert availability.operation_id == context.operation
    assert history.id == id and history.successful_at == availability.successful_at
    assert history.retention_class == :synthetic_minimum_history
    assert history.right_id == context.held.id and history.claim_id == context.held.claim_id

    assert history.purchase_id == context.row.purchase_id and
             history.recipient_id == context.p.account_id

    assert history.authority_receipt_digest == availability.authority_receipt_digest
  end

  defp assert_native_consumption(context, id, row, right, history) do
    assert row.state == :delivered and row.delivery_id == id
    assert row.accepted_at == context.row.accepted_at and row.claim_id == context.held.claim_id

    assert right.state == :consumed and right.id == context.held.id and
             right.claim_id == context.held.claim_id

    assert right.consumed_delivery_id == id and right.consumed_at == history.successful_at
  end

  defp assert_native_original_result(context, history) do
    assert Enum.reject(rows(PlanRight, context.p), &(&1.component == :assessment)) ==
             context.other_rights

    assert cutoff(context.row.purchase_id) == context.row.accepted_at
    assert latest_history(context.p.account_id).delivered_at == history.successful_at
    assert prepared_result(context.a) == context.result
    assert stored_report(context.result.id) == context.report
  end

  defp native_delivery_projection(context, id, history) do
    assert {:ok, projection} = Temperament.read_delivered_report(context.p.credentials, id)
    assert projection.state == :available and projection.delivery_ref == id

    assert projection.sections == context.report.sections and
             projection.report_ref == context.report.id

    assert projection.successful_at == history.successful_at and
             projection.locale == context.report.locale

    assert map_size(projection.sections) == 12
    projection
  end

  defp assert_native_delivery_retained(context, committed) do
    assert actual_history(context.p.account_id) == [committed.history]
    assert latest_history(context.p.account_id) == committed.latest
    assert credit(context.p) == committed.right

    assert Enum.reject(rows(PlanRight, context.p), &(&1.component == :assessment)) ==
             context.other_rights

    assert cutoff(context.row.purchase_id) == context.row.accepted_at

    assert @denied =
             Temperament.read_delivered_report(context.p.credentials, committed.availability.id)

    assert @denied =
             Temperament.deliver_report(
               context.p.credentials,
               context.a.id,
               context.operation,
               context.authority
             )
  end

  test "WELL-617 later actual annual delivery honors exact older consumed legacy baseline and new native anchor" do
    fixture(fn p, r, f ->
      {a, _result, _report, operation, authority} = prepare_native_delivery(p, r, f)
      assert {:ok, first} = Temperament.deliver_report(p.credentials, a.id, operation, authority)
      first_right = credit(p)

      baseline =
        Ash.get!(NewYou.Entitlements.AssessmentCreditEvidence, p.account_id, authorize?: false)

      assert {:ok, older_baseline} =
               Offers.set_credit(p, :held_unconsumed, %{
                 prior_evidence_id: baseline.evidence_id,
                 credit_id: first_right.id
               })

      assert %{anniversary: anniversary} = latest_history(p.account_id)

      assert {:ok, {:denied, :annual_interval}} =
               annual_eligibility(p.account_id, DateTime.add(anniversary, -1, :microsecond))

      assert {:ok, :ok} = annual_eligibility(p.account_id, anniversary)

      # Scoped TEST owner clocks represent the next civil-anniversary
      # journey; the host's wall clock and real sources remain untouched.
      Process.put({Commerce.AssessmentAdmissions, :clock}, anniversary)
      Process.put({Temperament.Attempts, :clock}, anniversary)
      Process.put({Temperament.Deliveries, :clock}, anniversary)

      try do
        second_purchase = dispute_assessment(p)
        second_request = %{r | purchase_id: second_purchase, operation_id: Ecto.UUID.generate()}
        second = complete_result(p, second_request)
        result = prepared_result(second)

        assert {:ok, %{state: :report_prepared}} =
                 Temperament.recover_report(p.credentials, second.id)

        report = stored_report(result.id)
        new_operation = Ecto.UUID.generate()
        new_authority = delivery_proof(p, second, result, report, new_operation)

        assert {:ok, next} =
                 Temperament.deliver_report(
                   p.credentials,
                   second.id,
                   new_operation,
                   new_authority
                 )

        assert next.successful_at == anniversary and next.delivery_ref != first.delivery_ref
        assert length(actual_history(p.account_id)) == 2

        assert %{delivered_at: ^anniversary, anniversary: next_anniversary} =
                 latest_history(p.account_id)

        assert {:ok, {:ok, :consumed}} =
                 Ash.transact(PlanRight, fn ->
                   Entitlements.ordinary_assessment_credit(p.account_id)
                 end)

        assert Ash.get!(NewYou.Entitlements.AssessmentCreditEvidence, p.account_id,
                 authorize?: false
               ).credit_id == older_baseline.credit_id

        assert {:ok, {:denied, :annual_interval}} =
                 annual_eligibility(
                   p.account_id,
                   DateTime.add(next_anniversary, -1, :microsecond)
                 )

        assert {:ok, :ok} = annual_eligibility(p.account_id, next_anniversary)

        assert {:ok, %{successful_at: original_at}} =
                 Temperament.read_delivered_report(p.credentials, first.delivery_ref)

        assert original_at == first.successful_at

        assert {:ok, %{successful_at: ^anniversary}} =
                 Temperament.read_delivered_report(p.credentials, next.delivery_ref)
      after
        Process.delete({Commerce.AssessmentAdmissions, :clock})
        Process.delete({Temperament.Attempts, :clock})
        Process.delete({Temperament.Deliveries, :clock})
      end
    end)
  end

  test "WELL-630 pure bounded inventory rejects overflow sentinel without truncation" do
    # Pure size oracle only; the actual owner query supplies at most 129
    # selected metadata rows. No delivery or ownership is granted by this.
    assert :ok = Temperament.HistoryMetadata.inventory_bound(List.duplicate(:fixture, 128))
    assert @denied = Temperament.HistoryMetadata.inventory_bound(List.duplicate(:fixture, 129))
    assert @denied = Temperament.HistoryMetadata.inventory_bound(:malformed)
  end

  test "WELL-630 exact own neutral metadata keyset, stale cursor and no business writes" do
    fixture(fn p, r, f ->
      assert {:ok, %{deliveries: [], next_cursor: nil}} =
               Temperament.list_retained_delivery_metadata(p.credentials, %{limit: 1, cursor: nil})

      foreign = Offers.verified_party()

      assert @denied =
               Temperament.list_retained_delivery_metadata(foreign.credentials, %{
                 limit: 1,
                 cursor: nil
               })

      assert :ok =
               SyntheticSuppression.allow_attempts(
                 proof(%{scope: :allow_attempts, subject_id: foreign.account_id})
               )

      assert {:ok, %{deliveries: [], next_cursor: nil}} =
               Temperament.list_retained_delivery_metadata(foreign.credentials, %{
                 limit: 16,
                 cursor: nil
               })

      {a, _, _, operation, authority} = prepare_native_delivery(p, r, f)
      assert {:ok, first} = Temperament.deliver_report(p.credentials, a.id, operation, authority)
      second = history_next_delivery(p, r, first)

      before = history_read_snapshot(p)
      first_metadata = Map.take(first, [:delivery_ref, :successful_at])
      second_metadata = Map.take(second, [:delivery_ref, :successful_at])

      assert {:ok, %{deliveries: [^second_metadata], next_cursor: cursor} = page} =
               Temperament.list_retained_delivery_metadata(p.credentials, %{limit: 1, cursor: nil})

      assert is_binary(cursor) and byte_size(cursor) <= 512

      assert {:ok, ^page} =
               Temperament.list_retained_delivery_metadata(p.credentials, %{limit: 1, cursor: nil})

      assert {:ok, %{deliveries: [^first_metadata], next_cursor: nil}} =
               Temperament.list_retained_delivery_metadata(p.credentials, %{
                 limit: 1,
                 cursor: cursor
               })

      assert {:ok, %{deliveries: [^second_metadata, ^first_metadata], next_cursor: nil}} =
               Temperament.list_retained_delivery_metadata(p.credentials, %{
                 limit: 16,
                 cursor: nil
               })

      for invalid <- [0, 17, "1"] do
        assert @denied =
                 Temperament.list_retained_delivery_metadata(p.credentials, %{
                   limit: invalid,
                   cursor: nil
                 })
      end

      for invalid <- [cursor <> "a", <<255>>, String.duplicate("a", 513), %{}, "not-a-token"] do
        assert @denied =
                 Temperament.list_retained_delivery_metadata(p.credentials, %{
                   limit: 1,
                   cursor: invalid
                 })
      end

      assert @denied =
               Temperament.list_retained_delivery_metadata(p.credentials, %{
                 limit: 2,
                 cursor: cursor
               })

      assert @denied =
               Temperament.list_retained_delivery_metadata(foreign.credentials, %{
                 limit: 1,
                 cursor: cursor
               })

      account = Ash.get!(NewYou.Identity.Account, p.account_id, authorize?: false)
      assert {:ok, other_session} = NewYou.Identity.PasswordSession.issue_current(account)
      assert other_session.session_id != p.credentials.session_id

      assert @denied =
               Temperament.list_retained_delivery_metadata(other_session, %{
                 limit: 1,
                 cursor: cursor
               })

      assert {:ok, %{deliveries: [^second_metadata], next_cursor: _}} =
               Temperament.list_retained_delivery_metadata(other_session, %{limit: 1, cursor: nil})

      assert {:error, _} =
               Ash.transact(Attempt, fn ->
                 assert @denied =
                          Temperament.list_retained_delivery_metadata(p.credentials, %{
                            limit: 1,
                            cursor: nil
                          })

                 Ash.DataLayer.rollback(Attempt, :history_nested)
               end)

      assert history_read_snapshot(p) == before
      assert [] == actual_history(foreign.account_id)

      # Prepare the third real delivery before the read. Hold the older
      # lookahead purchase so the reader must finish its initial inventory
      # and newer-source proof, then demonstrably wait on the old source.
      prepared = history_prepare_next_delivery(p, r, second, nil)
      older = Enum.find(actual_history(p.account_id), &(&1.id == first.delivery_ref))
      observation = {__MODULE__, :retained_history_append, make_ref()}

      holder = fn barrier ->
        assert {:ok, :held} =
                 Ash.transact(Commerce.Purchase, fn ->
                   assert {:ok, %{id: id}} =
                            Commerce.FixtureCorrectionSource.lock_purchase(older.purchase_id)

                   assert id == older.purchase_id
                   barrier.()
                   :held
                 end)

        :held
      end

      try do
        assert {:held, @denied} =
                 contend_at_commit(
                   holder,
                   fn ->
                     Temperament.list_retained_delivery_metadata(p.credentials, %{
                       limit: 1,
                       cursor: nil
                     })
                   end,
                   fn ->
                     Process.put(observation, history_deliver_prepared(p, prepared))
                   end
                 )

        assert %{delivery_ref: _, successful_at: _} = Process.get(observation)

        third = Process.get(observation)
        third_metadata = Map.take(third, [:delivery_ref, :successful_at])
        after_append = history_read_snapshot(p)

        assert @denied =
                 Temperament.list_retained_delivery_metadata(p.credentials, %{
                   limit: 1,
                   cursor: cursor
                 })

        assert {:ok,
                %{
                  deliveries: [^third_metadata, ^second_metadata, ^first_metadata],
                  next_cursor: nil
                }} =
                 Temperament.list_retained_delivery_metadata(p.credentials, %{
                   limit: 16,
                   cursor: nil
                 })

        assert history_read_snapshot(p) == after_append

        restrict(p, :session)

        assert @denied =
                 Temperament.list_retained_delivery_metadata(p.credentials, %{
                   limit: 1,
                   cursor: nil
                 })

        assert history_read_snapshot(p) == after_append
      after
        Process.delete(observation)
      end
    end)
  end

  test "WELL-630 withdrawn original lookahead cannot silently skip within otherwise lawful native inventory" do
    fixture(fn p, r, f ->
      {a, _, _, operation, authority} = prepare_native_delivery(p, r, f)
      assert {:ok, first} = Temperament.deliver_report(p.credentials, a.id, operation, authority)

      # Landed W628 owner proves this exact distinct closed neutral source
      # and explicit retirement transition; retirement alone retains V1 read.
      assert {:ok, :retired} = Temperament.retire_candidate(f.publisher, r.binding)

      assert {:ok, %{delivery_ref: original}} =
               Temperament.read_delivered_report(p.credentials, first.delivery_ref)

      assert original == first.delivery_ref

      neutral = package(2)

      subject =
        Enum.reduce(~w(questions en af), neutral, fn key, acc ->
          put_in(acc, [key, "q2"], neutral[key]["q1"])
        end)
        |> Map.put("scored", ["q1", "q2"])

      candidate = approved(f, subject)
      assert {:ok, ^candidate} = Temperament.publish_candidate(f.publisher, candidate)
      second_request = %{r | binding: candidate, locale: "af"}
      second = history_next_delivery(p, second_request, first, f)
      second_metadata = Map.take(second, [:delivery_ref, :successful_at])

      assert {:ok, %{deliveries: [^second_metadata], next_cursor: cursor}} =
               Temperament.list_retained_delivery_metadata(p.credentials, %{limit: 1, cursor: nil})

      assert {:ok, :withdrawn} = Temperament.withdraw_candidate(f.publisher, r.binding)
      assert @denied = Temperament.read_delivered_report(p.credentials, first.delivery_ref)

      assert {:ok, %{delivery_ref: id}} =
               Temperament.read_delivered_report(p.credentials, second.delivery_ref)

      assert id == second.delivery_ref

      before = history_read_snapshot(p)
      assert length(actual_history(p.account_id)) == 2

      assert @denied =
               Temperament.list_retained_delivery_metadata(p.credentials, %{limit: 1, cursor: nil})

      assert @denied =
               Temperament.list_retained_delivery_metadata(p.credentials, %{
                 limit: 1,
                 cursor: cursor
               })

      assert history_read_snapshot(p) == before
    end)
  end

  test "WELL-630 actual consumed original correction denies metadata without false empty" do
    with_dispute_delivery(fn p, r, f ->
      {a, _, _, operation, authority} = prepare_native_delivery(p, r, f)
      held = credit(p)
      payment = Ash.get!(Commerce.VerifiedPayment, held.payment_id, authorize?: false)
      provider_id = Offers.large_provider_id()

      assert {:ok, delivery} =
               Temperament.deliver_report(p.credentials, a.id, operation, authority)

      metadata = Map.take(delivery, [:delivery_ref, :successful_at])

      assert {:ok, %{deliveries: [^metadata], next_cursor: nil}} =
               Temperament.list_retained_delivery_metadata(p.credentials, %{limit: 1, cursor: nil})

      assert {:ok, dispute} =
               Commerce.PaystackDisputeReconciliation.admit_known(payment.id, provider_id)

      restricted = history_read_snapshot(p)

      assert @denied =
               Temperament.list_retained_delivery_metadata(p.credentials, %{limit: 1, cursor: nil})

      assert history_read_snapshot(p) == restricted
      qualify_delivery_dispute(dispute, payment, provider_id, :lost)
      ended = history_read_snapshot(p)
      assert credit(p).state == :ended

      assert @denied =
               Temperament.list_retained_delivery_metadata(p.credentials, %{limit: 1, cursor: nil})

      assert history_read_snapshot(p) == ended
      assert [%{id: id}] = actual_history(p.account_id)
      assert id == delivery.delivery_ref
    end)
  end

  for mode <- [:purpose_withdrawal, :deletion] do
    @history_disposition mode
    test "WELL-630 lawful #{@history_disposition} erases private source but cannot restore metadata" do
      fixture(fn p, r, f ->
        {a, result, _, operation, authority} = prepare_native_delivery(p, r, f)

        assert {:ok, delivery} =
                 Temperament.deliver_report(p.credentials, a.id, operation, authority)

        metadata = Map.take(delivery, [:delivery_ref, :successful_at])

        assert {:ok, %{deliveries: [^metadata], next_cursor: nil}} =
                 Temperament.list_retained_delivery_metadata(p.credentials, %{
                   limit: 1,
                   cursor: nil
                 })

        if @history_disposition == :deletion do
          assert :ok = restrict(p, :deletion)
        else
          assert :ok =
                   SyntheticSuppression.withdraw_attempts(
                     proof(%{scope: :withdraw_attempts, subject_id: p.account_id})
                   )
        end

        before = history_read_snapshot(p)
        assert [] == rows(Attempt, p)
        assert is_nil(stored_report(result.id))
        assert [%{id: id}] = actual_history(p.account_id)
        assert id == delivery.delivery_ref

        assert @denied =
                 Temperament.list_retained_delivery_metadata(p.credentials, %{
                   limit: 1,
                   cursor: nil
                 })

        assert history_read_snapshot(p) == before
      end)
    end
  end

  # Actual current annual admission is used to create each new original
  # delivery. The history read itself never invokes this eligibility path.
  defp history_next_delivery(p, r, previous, interpretation \\ nil),
    do: history_deliver_prepared(p, history_prepare_next_delivery(p, r, previous, interpretation))

  defp history_prepare_next_delivery(p, r, %{successful_at: previous_at}, interpretation) do
    # The current owner correctly refuses a persisted future receipt when
    # the scoped synthetic journey clock has been restored to wall time.
    # Read the actual latest receipt at its exact previously witnessed
    # successful time, never invent a new anniversary or bypass the owner.
    assert %{delivered_at: ^previous_at, anniversary: anniversary} =
             history_clock(previous_at, fn -> latest_history(p.account_id) end)

    history_clock(anniversary, fn ->
      purchase = dispute_assessment(p)
      request = %{r | purchase_id: purchase, operation_id: Ecto.UUID.generate()}

      if interpretation do
        {a, _result, _report, operation, authority, _item} =
          retained_label_delivery(p, request, interpretation, [{"q1", "o2"}, {"q2", "o3"}], false)

        {a, operation, authority, anniversary}
      else
        a = complete_result(p, request)
        result = prepared_result(a)
        assert {:ok, %{state: :report_prepared}} = Temperament.recover_report(p.credentials, a.id)
        report = stored_report(result.id)
        operation = Ecto.UUID.generate()
        authority = delivery_proof(p, a, result, report, operation)
        {a, operation, authority, anniversary}
      end
    end)
  end

  defp history_deliver_prepared(p, {a, operation, authority, anniversary}) do
    history_clock(anniversary, fn ->
      assert {:ok, delivery} =
               Temperament.deliver_report(p.credentials, a.id, operation, authority)

      delivery
    end)
  end

  defp history_clock(at, run) do
    keys = [
      {Commerce.AssessmentAdmissions, :clock},
      {Temperament.Attempts, :clock},
      {Temperament.Deliveries, :clock}
    ]

    previous = Enum.map(keys, &{&1, Process.get(&1)})
    Enum.each(keys, &Process.put(&1, at))

    try do
      run.()
    after
      Enum.each(previous, fn
        {key, nil} -> Process.delete(key)
        {key, value} -> Process.put(key, value)
      end)
    end
  end

  defp history_read_snapshot(p) do
    attempts = rows(Attempt, p)

    %{
      attempts: attempts,
      results: Enum.map(attempts, &prepared_result/1),
      reports:
        Enum.map(attempts, fn attempt ->
          if result = prepared_result(attempt), do: stored_report(result.id)
        end),
      histories: rows(AssessmentDeliveryHistory, p),
      availabilities: rows(AssessmentAvailability, p),
      rights: rows(PlanRight, p),
      selections: rows(NewYou.Temperament.ProfileSelection, p)
    }
  end

  for winner <- [:delivery, :deletion] do
    @availability_winner winner
    test "WELL-617 actual independent delivery vs lawful deletion #{@availability_winner} first" do
      fixture(fn p, r, f ->
        {a, result, _report, operation, authority} = prepare_native_delivery(p, r, f)
        deliver = fn -> Temperament.deliver_report(p.credentials, a.id, operation, authority) end
        remove = fn -> restrict(p, :deletion) end

        case @availability_winner do
          :delivery ->
            assert {{:ok, receipt}, :ok} = contend(deliver, remove)
            assert [%{id: id, successful_at: at}] = actual_history(p.account_id)
            assert id == receipt.delivery_ref and at == receipt.successful_at
            assert credit(p).state == :consumed
            assert @denied = Temperament.read_delivered_report(p.credentials, id)

          :deletion ->
            assert {:ok, @denied} = contend(remove, deliver)
            assert [] == actual_history(p.account_id)
            assert is_nil(credit(p).consumed_delivery_id)
        end

        assert is_nil(prepared_result(a)) and is_nil(stored_report(result.id))
      end)
    end
  end

  defp with_dispute_delivery(run) do
    P805.with_credential_fixture(fn ->
      f = with_publisher(parties())
      c = approved(f, package())
      assert {:ok, ^c} = Temperament.publish_candidate(f.publisher, c)
      p = Offers.verified_party()
      assert :ok = Offers.establish_clear_eligibility(p)
      id = dispute_assessment(p)

      assert :ok =
               SyntheticSuppression.allow_attempts(
                 proof(%{scope: :allow_attempts, subject_id: p.account_id})
               )

      r = %{
        purchase_id: id,
        author_id: f.author.id,
        binding: c,
        locale: "en",
        operation_id: Ecto.UUID.generate()
      }

      run.(p, r, f)
    end)
  end

  defp dispute_webhook(payment, dispute, status, resolution, key) do
    receipt =
      Ash.get!(Commerce.HostedPaymentReceipt, payment.provider_receipt_id, authorize?: false)

    event = %{
      "event" =>
        if(status == "pending", do: "charge.dispute.create", else: "charge.dispute.resolve"),
      "data" => %{
        "id" => dispute,
        "domain" => "test",
        "status" => status,
        "resolution" => resolution,
        "refund_amount" => receipt.amount_minor,
        "currency" => receipt.currency,
        "transaction" => %{
          "id" => payment.provider_transaction_id,
          "domain" => "test",
          "reference" => receipt.reference,
          "amount" => receipt.amount_minor,
          "currency" => receipt.currency
        }
      }
    }

    raw = Jason.encode!(event)
    signature = Base.encode16(:crypto.mac(:hmac, :sha512, key, raw), case: :lower)
    assert :ok = Commerce.HostedPaymentEvidence.ingest_paystack_dispute_fixture(raw, [signature])
  end

  defp qualify_delivery_dispute(
         dispute_id,
         payment,
         provider_id,
         outcome,
         while_suspended \\ fn -> :ok end
       ) do
    require Ash.Query
    previous = Application.get_env(:new_you, :fixture_webhook_key)
    key = :crypto.strong_rand_bytes(32)
    Application.put_env(:new_you, :fixture_webhook_key, key)

    try do
      dispute_webhook(payment, provider_id, "pending", nil, key)
      assert :ok = Commerce.deliver_paystack_dispute(dispute_id)
      disputed = Ash.get!(Commerce.PaystackDisputeCase, dispute_id, authorize?: false)
      assert disputed.qualified_effect == :suspend

      assert %{state: :suspended} =
               Ash.get!(
                 PlanRight,
                 Ash.read_one!(
                   Ash.Query.filter(
                     PlanRight,
                     payment_id == ^payment.id and component == :assessment
                   ),
                   authorize?: false
                 ).id,
                 authorize?: false
               )

      while_suspended.()

      dispute_webhook(payment, provider_id, "resolved", "declined", key)
      current = Ash.get!(Commerce.PaystackDisputeCase, dispute_id, authorize?: false)

      receipt =
        Ash.get!(Commerce.PaystackDisputeReceipt, current.last_receipt_id, authorize?: false)

      authority =
        proof(%{
          scope: :paystack_dispute_terminal_qualification,
          qualification: :controlled_terminal_fixture,
          outcome: outcome,
          payment_id: current.payment_id,
          dispute_id: current.dispute_id,
          receipt_id: receipt.id,
          source: receipt.source,
          provider_status: receipt.provider_status,
          resolution: receipt.resolution,
          component_scope: :payment,
          effect_version: current.effect_version,
          reconcile_version: current.reconcile_version
        })

      assert {:ok, _} =
               Ash.update(
                 current,
                 %{
                   outcome: outcome,
                   evidence_receipt_id: receipt.id,
                   component_scope: :payment,
                   terminal_evidence: %{fields: authority.fields, signature: authority.signature}
                 },
                 action: :qualify_test_outcome,
                 authorize?: false
               )

      assert :ok = Commerce.deliver_paystack_dispute(dispute_id)
    after
      if previous,
        do: Application.put_env(:new_you, :fixture_webhook_key, previous),
        else: Application.delete_env(:new_you, :fixture_webhook_key)
    end
  end

  defp delivery_correction_outcome(:restore_after_delivery), do: :restored
  defp delivery_correction_outcome(:end_after_delivery), do: :lost

  defp assert_delivery_correction_result(:restored, p, id, report) do
    assert credit(p).state == :consumed

    assert {:ok, %{report_ref: report_id}} =
             Temperament.read_delivered_report(p.credentials, id)

    assert report_id == report.id
  end

  defp assert_delivery_correction_result(:lost, p, id, _report) do
    assert credit(p).state == :ended
    assert @denied = Temperament.read_delivered_report(p.credentials, id)
  end

  for mode <- [:correction_first, :restore_after_delivery, :end_after_delivery] do
    @delivery_correction mode
    test "WELL-617 actual original provider-qualified restriction #{@delivery_correction} preserves consumption/history truth" do
      with_dispute_delivery(fn p, r, f ->
        {a, _result, report, operation, authority} = prepare_native_delivery(p, r, f)
        held = credit(p)
        payment = Ash.get!(Commerce.VerifiedPayment, held.payment_id, authorize?: false)
        provider_id = Offers.large_provider_id()

        restrict_source = fn ->
          Commerce.PaystackDisputeReconciliation.admit_known(payment.id, provider_id)
        end

        deliver = fn -> Temperament.deliver_report(p.credentials, a.id, operation, authority) end

        case @delivery_correction do
          :correction_first ->
            assert {{:ok, dispute}, @denied} = contend(restrict_source, deliver)
            assert [] == actual_history(p.account_id)
            assert held == credit(p)
            qualify_delivery_dispute(dispute, payment, provider_id, :lost)
            assert credit(p).state == :ended and is_nil(credit(p).consumed_delivery_id)
            assert @denied = deliver.()

          mode ->
            assert {{:ok, response}, {:ok, dispute}} = contend(deliver, restrict_source)
            consumed = credit(p)
            assert consumed.state == :consumed

            assert @denied =
                     Temperament.read_delivered_report(p.credentials, response.delivery_ref)

            outcome = delivery_correction_outcome(mode)
            qualify_delivery_dispute(dispute, payment, provider_id, outcome)
            assert credit(p).consumed_delivery_id == response.delivery_ref

            assert credit(p).claim_id == consumed.claim_id and
                     credit(p).consumed_at == consumed.consumed_at

            assert [%{id: id, successful_at: at}] = actual_history(p.account_id)
            assert id == response.delivery_ref and at == response.successful_at

            assert_delivery_correction_result(outcome, p, id, report)
        end
      end)
    end
  end

  # W623 uses the actual qualifying owner transition; the scoped clock only
  # advances the synthetic journey. No test injects a successful history row.
  defp at_checkout_clock(at, run) do
    keys = [{Commerce.AssessmentAdmissions, :clock}, {Temperament.Deliveries, :clock}]
    before = Enum.map(keys, &{&1, Process.get(&1)})
    Enum.each(keys, &Process.put(&1, at))

    try do
      run.()
    after
      Enum.each(before, fn
        {key, nil} -> Process.delete(key)
        {key, value} -> Process.put(key, value)
      end)
    end
  end

  defp leap_delivery(p, r, f) do
    {a, _result, _report, operation, authority} = prepare_native_delivery(p, r, f)
    delivered_at = ~U[2028-02-28 22:30:00.000000Z]
    anniversary = ~U[2029-02-27 22:30:00.000000Z]

    receipt =
      at_checkout_clock(delivered_at, fn ->
        assert {:ok, receipt} =
                 Temperament.deliver_report(p.credentials, a.id, operation, authority)

        assert receipt.successful_at == delivered_at

        assert %{delivered_at: ^delivered_at, anniversary: ^anniversary} =
                 latest_history(p.account_id)

        receipt
      end)

    assert [%{id: id, successful_at: ^delivered_at}] = actual_history(p.account_id)
    assert id == receipt.delivery_ref
    {receipt, anniversary}
  end

  defp actual_offer(p, product) do
    authority = Offers.parties(Offers.verified_party(), p)
    {authority, Offers.acceptance(Offers.quote!(authority, product))}
  end

  defp purchase_for(request, p) do
    Enum.find(rows(Commerce.Purchase, p), &(&1.operation_id == request.operation_id))
  end

  defp assert_checkout_denied(p, product, expected_state, expected_reason, plan) do
    {authority, request} = actual_offer(p, product)
    expected = checkout_denial(product, plan)
    assert {:error, ^expected} = OfferAdmission.accept(authority, request)
    assert is_nil(purchase_for(request, p))

    assert %{state: ^expected_state, decision: ^expected_reason} =
             Ash.get!(Commerce.PurchaseQuote, request.quote_id, authorize?: false)
  end

  defp checkout_denial(:assessment, _), do: :assessment_unavailable

  defp checkout_denial(:bundle, plan),
    do: {:assessment_unavailable, %{product: :plan, price_version: plan.price_version}}

  defp assert_plan_purchase_without_assessment(p, prepared \\ nil) do
    before_rights = rows(PlanRight, p)
    {authority, request} = prepared || actual_offer(p, :plan)

    assert {:ok, %{terms: %{components: components}} = accepted} =
             OfferAdmission.accept(authority, request)

    assert Map.keys(components) == [:plan]

    assert is_nil(
             Ash.get!(Commerce.AssessmentAdmission, accepted.purchase_id,
               authorize?: false,
               error?: false
             )
           )

    assert before_rights == rows(PlanRight, p)
  end

  for {product, offset} <- [{:assessment, 0}, {:bundle, 1}] do
    @annual_purchase_product product
    @annual_purchase_offset offset
    test "WELL-623 actual native leap-day delivery gates #{@annual_purchase_product} checkout before and at/after civil anniversary" do
      with_dispute_delivery(fn p, r, f ->
        {receipt, anniversary} = leap_delivery(p, r, f)
        assessment = Offers.publish!(:assessment)
        bundle = Offers.publish!(:bundle)
        plan = Offers.publish!(:plan)
        original_rights = rows(PlanRight, p)
        assert assessment.product == :assessment and bundle.product == :bundle

        at_checkout_clock(DateTime.add(anniversary, -1, :microsecond), fn ->
          assert_checkout_denied(p, :assessment, :rejected, :annual_interval, plan)
          assert_checkout_denied(p, :bundle, :rejected, :annual_interval, plan)
          assert_plan_purchase_without_assessment(p)
          assert %{delivered_at: at, anniversary: ^anniversary} = latest_history(p.account_id)
          assert at == receipt.successful_at
        end)

        at_checkout_clock(DateTime.add(anniversary, @annual_purchase_offset, :microsecond), fn ->
          {authority, request} = actual_offer(p, @annual_purchase_product)
          assert {:ok, accepted} = OfferAdmission.accept(authority, request)
          assert {:ok, ^accepted} = OfferAdmission.accept(authority, request)

          assert %{state: :pending} =
                   Ash.get!(Commerce.AssessmentAdmission, accepted.purchase_id, authorize?: false)

          assert Enum.sort(Map.keys(accepted.terms.components)) ==
                   expected_components_for_annual(@annual_purchase_product)

          assert %{id: id} = purchase_for(request, p)
          assert id == accepted.purchase_id
          assert original_rights == rows(PlanRight, p)
          assert_checkout_denied(p, :assessment, :rejected, :competing_purchase, plan)
          assert %{delivered_at: at, anniversary: ^anniversary} = latest_history(p.account_id)
          assert at == receipt.successful_at
        end)
      end)
    end
  end

  defp expected_components_for_annual(:assessment), do: [:assessment]
  defp expected_components_for_annual(:bundle), do: [:assessment, :plan]

  test "WELL-623 actual held and restorable suspended ordinary credit blocks assessment and bundle while Plan stays independent" do
    with_dispute_delivery(fn p, r, _ ->
      assert {:ok, a} = Temperament.start_attempt(p.credentials, r)

      assert {:ok, _} =
               Temperament.save_progress(p.credentials, a.id, edit(a, 0, %{"q1" => "o1"}))

      held = credit(p)
      assert held.state == :held_unconsumed and is_nil(held.consumed_delivery_id)
      assert [] == actual_history(p.account_id)
      plan = Offers.publish!(:plan)
      Offers.publish!(:bundle)
      assert_checkout_denied(p, :assessment, :rejected, :unused_credit, plan)
      assert_checkout_denied(p, :bundle, :rejected, :unused_credit, plan)
      assert_plan_purchase_without_assessment(p)

      payment = Ash.get!(Commerce.VerifiedPayment, held.payment_id, authorize?: false)
      provider_id = Offers.large_provider_id()

      assert {:ok, dispute} =
               Commerce.PaystackDisputeReconciliation.admit_known(payment.id, provider_id)

      qualify_delivery_dispute(dispute, payment, provider_id, :restored, fn ->
        suspended = credit(p)
        assert suspended.state == :suspended and suspended.claim_id == held.claim_id
        assert is_nil(suspended.consumed_delivery_id)
        assert_checkout_denied(p, :assessment, :rejected, :unused_credit, plan)
        assert_checkout_denied(p, :bundle, :rejected, :unused_credit, plan)
        assert_plan_purchase_without_assessment(p)
      end)

      restored = credit(p)
      assert restored.state == :held_unconsumed and restored.claim_id == held.claim_id
      assert is_nil(restored.consumed_delivery_id) and [] == actual_history(p.account_id)
      assert_checkout_denied(p, :assessment, :rejected, :unused_credit, plan)
      assert_checkout_denied(p, :bundle, :rejected, :unused_credit, plan)
    end)
  end

  for {first_product, other_product} <- [{:assessment, :bundle}, {:bundle, :assessment}] do
    @first_admission_product first_product
    @other_admission_product other_product
    test "WELL-623 actual native history rejects unknown evidence and serializes #{@first_admission_product}-first opposing payable purchase after anniversary" do
      with_dispute_delivery(fn p, r, f ->
        {receipt, anniversary} = leap_delivery(p, r, f)
        plan = Offers.publish!(:plan)
        Offers.publish!(:assessment)
        Offers.publish!(:bundle)
        original_rights = rows(PlanRight, p)
        id = receipt.delivery_ref
        {first_authority, first} = actual_offer(p, @first_admission_product)
        {other_authority, other} = actual_offer(p, @other_admission_product)
        plan_checkout = actual_offer(p, :plan)
        first_denial = checkout_denial(@first_admission_product, plan)

        at_checkout_clock(anniversary, fn ->
          # Isolated rollback witness of unavailable durable T evidence; no
          # constraint is disabled and no corrupt state survives the test cut.
          assert {:error, _} =
                   Ash.transact(Attempt, fn ->
                     NewYou.Repo.query!(
                       "DELETE FROM temperament_assessment_delivery_history WHERE id=$1",
                       [Ecto.UUID.dump!(id)]
                     )

                     assert {:error, ^first_denial} =
                              OfferAdmission.accept(first_authority, first)

                     assert %{state: :reconciling, decision: :delivery_evidence_unavailable} =
                              Ash.get!(Commerce.PurchaseQuote, first.quote_id, authorize?: false)

                     assert is_nil(purchase_for(first, p))
                     assert_plan_purchase_without_assessment(p, plan_checkout)
                     Ash.DataLayer.rollback(Attempt, :restore_history)
                   end)

          assert %{delivered_at: at, anniversary: ^anniversary} = latest_history(p.account_id)
          assert at == receipt.successful_at
        end)

        first_accept = fn ->
          at_checkout_clock(anniversary, fn -> OfferAdmission.accept(first_authority, first) end)
        end

        other_accept = fn ->
          at_checkout_clock(anniversary, fn -> OfferAdmission.accept(other_authority, other) end)
        end

        expected = checkout_denial(@other_admission_product, plan)

        assert {{:ok, accepted}, {:error, ^expected}} =
                 contend(first_accept, other_accept, fn ->
                   assert is_nil(purchase_for(first, p)) and is_nil(purchase_for(other, p))
                 end)

        assert {:ok, ^accepted} = first_accept.()
        assert %{id: purchase_id} = purchase_for(first, p)
        assert purchase_id == accepted.purchase_id
        assert is_nil(purchase_for(other, p))

        assert %{state: :rejected, decision: :competing_purchase} =
                 Ash.get!(Commerce.PurchaseQuote, other.quote_id, authorize?: false)

        require Ash.Query

        assert [pending] =
                 Commerce.AssessmentAdmission
                 |> Ash.Query.filter(recipient_id == ^p.account_id and state in [:pending, :paid])
                 |> Ash.read!(authorize?: false)

        assert pending.purchase_id == purchase_id and pending.state == :pending
        assert original_rights == rows(PlanRight, p)

        assert at_checkout_clock(anniversary, fn -> latest_history(p.account_id) end).delivered_at ==
                 receipt.successful_at

        {fresh_authority, fresh} = actual_offer(p, :assessment)
        restrict(p, :deletion)
        assert [%{id: ^id, successful_at: at}] = actual_history(p.account_id)
        assert at == receipt.successful_at and original_rights == rows(PlanRight, p)
        assert {:error, _} = other_accept.()

        assert {:error, _} =
                 at_checkout_clock(anniversary, fn ->
                   OfferAdmission.accept(fresh_authority, fresh)
                 end)

        assert is_nil(purchase_for(fresh, p))
      end)
    end
  end

  defp retained_label_delivery(p, request, f, selections, feedback?) do
    assert {:ok, attempt} = Temperament.start_attempt(p.credentials, request)

    revision =
      if feedback? do
        assert {:ok, %{revision: 1, feedback: true}} =
                 Temperament.save_progress(
                   p.credentials,
                   attempt.id,
                   edit(attempt, 0, {:feedback, true})
                 )

        1
      else
        0
      end

    saved_revision =
      Enum.reduce(selections, revision, fn {question, option}, prior ->
        assert {:ok, %{revision: saved}} =
                 Temperament.save_progress(
                   p.credentials,
                   attempt.id,
                   edit(attempt, prior, %{question => option})
                 )

        assert saved == prior + 1
        saved
      end)

    assert {:ok, _} =
             Temperament.submit_attempt(
               p.credentials,
               attempt.id,
               submission_request(attempt, saved_revision)
             )

    assert {:ok, %{state: :result_prepared}} =
             Temperament.recover_submission(p.credentials, attempt.id)

    result = prepared_result(attempt)
    {item, reviews} = interpretation_review(f, request)
    approve_interpretation(f, item, reviews)

    assert {:ok, %{state: :report_prepared}} =
             Temperament.recover_report(p.credentials, attempt.id)

    report = stored_report(result.id)
    operation = Ecto.UUID.generate()
    authority = delivery_proof(p, attempt, result, report, operation)
    {attempt, result, report, operation, authority, item}
  end

  test "WELL-628 own retained submitted labels follow exact two original source versions without annual re-gate" do
    fixture(fn p, r, f ->
      {a, _result, _report, operation, authority, _item} =
        retained_label_delivery(p, r, f, [{"q1", "o1"}], true)

      assert {:error, _} =
               Ash.transact(Attempt, fn ->
                 assert {:ok, %{delivery_ref: id}} =
                          Temperament.deliver_report(p.credentials, a.id, operation, authority)

                 assert @denied = Temperament.read_delivered_answers(p.credentials, id)
                 send(self(), :retained_labels_rollback)
                 Ash.DataLayer.rollback(Attempt, :retained_labels_cut)
               end)

      assert_receive :retained_labels_rollback
      assert [] == actual_history(p.account_id)
      assert is_nil(credit(p).consumed_delivery_id)
      assert {:ok, first} = Temperament.deliver_report(p.credentials, a.id, operation, authority)
      first_read = %{locale: "en", rows: [{"Test", "One"}]}

      assert {:ok, ^first_read} =
               Temperament.read_delivered_answers(p.credentials, first.delivery_ref)

      first_row = Ash.get!(Attempt, a.id, authorize?: false)
      assert first_row.feedback == true and first_row.frozen_revision == 2
      assert @denied = Temperament.read_delivered_answers(f.payer.credentials, first.delivery_ref)

      assert @denied =
               Temperament.read_delivered_answers(f.methodology.credentials, first.delivery_ref)

      assert @denied =
               Temperament.read_delivered_answers(
                 Offers.verified_party().credentials,
                 first.delivery_ref
               )

      assert @denied = Temperament.read_delivered_answers(p.credentials, Ecto.UUID.generate())
      assert {:ok, :retired} = Temperament.retire_candidate(f.publisher, r.binding)

      assert {:ok, ^first_read} =
               Temperament.read_delivered_answers(p.credentials, first.delivery_ref)

      # Keep the existing closed neutral vocabulary intact; the successor is a
      # genuinely different, two-question approved version, not arbitrary copy.
      neutral = package(2)

      subject =
        Enum.reduce(~w(questions en af), neutral, fn key, acc ->
          put_in(acc, [key, "q2"], neutral[key]["q1"])
        end)
        |> Map.put("scored", ["q1", "q2"])

      binding = approved(f, subject)
      assert {:ok, ^binding} = Temperament.publish_candidate(f.publisher, binding)
      assert %{anniversary: anniversary} = latest_history(p.account_id)
      Process.put({Commerce.AssessmentAdmissions, :clock}, anniversary)
      Process.put({Temperament.Attempts, :clock}, anniversary)
      Process.put({Temperament.Deliveries, :clock}, anniversary)

      try do
        second_request = %{
          r
          | purchase_id: dispute_assessment(p),
            binding: binding,
            locale: "af",
            operation_id: Ecto.UUID.generate()
        }

        {second_attempt, second_result, second_report, submit, proof, item} =
          retained_label_delivery(p, second_request, f, [{"q1", "o2"}, {"q2", "o3"}], false)

        assert {:ok, second} =
                 Temperament.deliver_report(p.credentials, second_attempt.id, submit, proof)

        assert second.delivery_ref != first.delivery_ref and second.successful_at == anniversary
        second_read = %{locale: "af", rows: [{"Toets", "Twee"}, {"Toets", "Drie"}]}
        original_rights = rights(p)
        original_history = actual_history(p.account_id) |> Enum.sort_by(& &1.id)
        assert length(original_history) == 2
        assert {:ok, {:denied, :annual_interval}} = annual_eligibility(p.account_id, anniversary)

        assert {:ok, ^first_read} =
                 Temperament.read_delivered_answers(p.credentials, first.delivery_ref)

        assert {:ok, ^second_read} =
                 Temperament.read_delivered_answers(p.credentials, second.delivery_ref)

        assert {:ok, ^second_read} =
                 P805.independent_fixture_task(fn ->
                   Temperament.read_delivered_answers(p.credentials, second.delivery_ref)
                 end)
                 |> Task.await(15_000)

        assert first_row == Ash.get!(Attempt, a.id, authorize?: false)
        assert prepared_result(second_attempt) == second_result
        assert stored_report(second_result.id) == second_report
        assert rights(p) == original_rights
        assert Enum.sort_by(actual_history(p.account_id), & &1.id) == original_history

        assert {:ok, :withdrawn} = Temperament.withdraw_candidate(f.publisher, r.binding)
        assert @denied = Temperament.read_delivered_answers(p.credentials, first.delivery_ref)

        assert {:ok, ^second_read} =
                 Temperament.read_delivered_answers(p.credentials, second.delivery_ref)

        assert {:ok, :withdrawn} =
                 AssessmentInterpretations.withdraw(f.publisher, item.id, item.digest)

        assert @denied = Temperament.read_delivered_answers(p.credentials, second.delivery_ref)
        assert :ok = restrict(p, :deletion)
        assert @denied = Temperament.read_delivered_answers(p.credentials, first.delivery_ref)
        assert @denied = Temperament.read_delivered_answers(p.credentials, second.delivery_ref)
        assert [] == rows(Attempt, p)
        assert Enum.sort_by(actual_history(p.account_id), & &1.id) == original_history

        assert Enum.all?(original_history, fn h ->
                 right = Ash.get!(PlanRight, h.right_id, authorize?: false)
                 right.consumed_delivery_id == h.id and right.consumed_at == h.successful_at
               end)
      after
        Process.delete({Commerce.AssessmentAdmissions, :clock})
        Process.delete({Temperament.Attempts, :clock})
        Process.delete({Temperament.Deliveries, :clock})
      end
    end)
  end

  test "WELL-628 revoked session cannot read exact own committed labels or change history" do
    fixture(fn p, r, f ->
      {a, _result, _report, operation, authority} = prepare_native_delivery(p, r, f)

      assert {:ok, receipt} =
               Temperament.deliver_report(p.credentials, a.id, operation, authority)

      assert {:ok, %{locale: "en", rows: [{"Test", "One"}]}} =
               Temperament.read_delivered_answers(p.credentials, receipt.delivery_ref)

      before = {rights(p), actual_history(p.account_id)}
      assert :ok = restrict(p, :session)
      assert @denied = Temperament.read_delivered_answers(p.credentials, receipt.delivery_ref)
      assert {rights(p), actual_history(p.account_id)} == before
    end)
  end

  test "WELL-628 natural current session expiry at late retained-label projection denies disclosure" do
    fixture(fn p, r, f ->
      {a, result, report, operation, authority} = prepare_native_delivery(p, r, f)

      assert {:ok, receipt} =
               Temperament.deliver_report(p.credentials, a.id, operation, authority)

      read = fn -> Temperament.read_delivered_answers(p.credentials, receipt.delivery_ref) end
      assert {:ok, %{locale: "en", rows: [{"Test", "One"}]}} = read.()
      before = {rights(p), actual_history(p.account_id)}
      deadline = DateTime.add(DateTime.utc_now(:second), 5)

      assert %{num_rows: 1} =
               NewYou.Repo.query!("UPDATE sessions SET expires_at = $1 WHERE id = $2", [
                 DateTime.to_naive(deadline),
                 Ecto.UUID.dump!(p.credentials.session_id)
               ])

      holder = retained_labels_holder(read)

      assert @denied =
               holder.(fn ->
                 now = DateTime.utc_now()
                 assert DateTime.before?(now, deadline)
                 send(self(), :retained_projection_before_expiry)
                 Process.sleep(DateTime.diff(deadline, now, :millisecond) + 1)
                 refute DateTime.before?(DateTime.utc_now(), deadline)
                 send(self(), :retained_projection_after_expiry)
               end)

      assert_receive :retained_projection_before_expiry
      assert_receive :retained_projection_after_expiry
      assert @denied = read.()
      assert {rights(p), actual_history(p.account_id)} == before
      assert prepared_result(a) == result and stored_report(result.id) == report
    end)
  end

  defp retained_labels_holder(read) do
    fn barrier ->
      key = make_ref()
      event = [:new_you, :temperament, :retained_answers, :checkpoint]

      :ok =
        :telemetry.attach(key, event, &__MODULE__.retained_labels_checkpoint/4, {self(), barrier})

      try do
        read.()
      after
        :telemetry.detach(key)
      end
    end
  end

  def retained_labels_checkpoint(_, _, %{stage: :projection_ready}, {owner, barrier})
      when owner == self(), do: barrier.()

  def retained_labels_checkpoint(_, _, _, _), do: :ok

  for kind <- [:correction, :deletion], winner <- [:read, :restriction] do
    @retained_kind kind
    @retained_winner winner
    test "WELL-628 actual independent retained answer read vs #{@retained_kind} #{@retained_winner} first" do
      with_dispute_delivery(fn p, r, f ->
        {a, result, _report, operation, authority} = prepare_native_delivery(p, r, f)

        assert {:ok, receipt} =
                 Temperament.deliver_report(p.credentials, a.id, operation, authority)

        expected = %{locale: "en", rows: [{"Test", "One"}]}
        consumed = credit(p)
        history = actual_history(p.account_id)
        read = fn -> Temperament.read_delivered_answers(p.credentials, receipt.delivery_ref) end
        payment = Ash.get!(Commerce.VerifiedPayment, consumed.payment_id, authorize?: false)
        provider_id = Offers.large_provider_id()
        restriction = retained_restriction(@retained_kind, p, payment, provider_id)

        outcome = retained_label_order(@retained_winner, read, restriction, expected)

        assert @denied = read.()
        assert actual_history(p.account_id) == history
        right = Ash.get!(PlanRight, consumed.id, authorize?: false)

        assert right.consumed_delivery_id == receipt.delivery_ref and
                 right.consumed_at == receipt.successful_at

        assert right.claim_id == consumed.claim_id

        assert_retained_restriction(
          @retained_kind,
          outcome,
          p,
          payment,
          provider_id,
          result,
          read,
          expected
        )
      end)
    end
  end

  defp retained_label_order(:read, read, restriction, expected) do
    assert {{:ok, ^expected}, outcome} =
             contend_at_commit(retained_labels_holder(read), restriction)

    outcome
  end

  defp retained_label_order(:restriction, read, restriction, _expected) do
    assert {outcome, @denied} = contend(restriction, read)
    outcome
  end

  defp retained_restriction(:correction, _p, payment, provider_id),
    do: fn -> Commerce.PaystackDisputeReconciliation.admit_known(payment.id, provider_id) end

  defp retained_restriction(:deletion, p, _payment, _provider_id),
    do: fn -> restrict(p, :deletion) end

  defp assert_retained_restriction(
         :correction,
         {:ok, dispute},
         p,
         payment,
         provider_id,
         result,
         read,
         expected
       ) do
    qualify_delivery_dispute(dispute, payment, provider_id, :restored)
    assert {:ok, ^expected} = read.()
    assert stored_report(result.id)
    assert credit(p).state == :consumed
  end

  defp assert_retained_restriction(
         :deletion,
         :ok,
         p,
         _payment,
         _provider_id,
         result,
         read,
         _expected
       ) do
    assert @denied = read.()
    assert [] == rows(Attempt, p)
    assert is_nil(stored_report(result.id))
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
