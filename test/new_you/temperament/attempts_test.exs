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
      assert @denied = Temperament.attempt_status(p.credentials, a.id)
      assert @denied = Communications.assessment_warning(p.credentials, a.id)
    end)
  end

  for change <- [:withdrawal, :deletion] do
    @change change
    test "AC036/070 terminal #{@change} erases private attempt and reminder" do
      fixture(fn p, r, _ ->
        assert {:ok, a} = Temperament.start_attempt(p.credentials, r)

        shift(a, 673)
        assert {:ok, :posted} = Communications.execute_assessment_warning(a.id)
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
    fixture(fn p, r, _ ->
      sentinel = String.duplicate("private-sentinel", 4096)
      needles = [sentinel, r.operation_id, Ecto.UUID.dump!(r.operation_id), p.credentials.token]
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
            send(self(), {:admitted, a})
          end)

        assert :binary.match(log, needles) == :nomatch
        refute_received :leaked
        NewYou.Repo.query!("SELECT $1::text", [sentinel], log: false)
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
    end)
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

  for effect <- [:admission, :retry, :status, :post, :inbox] do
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
            :status -> fn -> Temperament.attempt_status(p.credentials, a.id) end
            :post -> fn -> Communications.execute_assessment_warning(a.id) end
            :inbox -> fn -> Communications.assessment_warning(p.credentials, a.id) end
            _ -> start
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
      assert @denied = Communications.execute_assessment_warning(a.id)
      assert is_nil(receipt(a.id))
      Ash.update!(held, %{}, action: :restore_component, authorize?: false)
      prior = Ash.get!(AssessmentDeliveryEvidence, p.account_id, authorize?: false)

      assert {:ok, unknown} =
               set_delivery(p, :unavailable, %{prior_evidence_id: prior.evidence_id})

      assert @denied = Communications.execute_assessment_warning(a.id)
      assert is_nil(receipt(a.id))

      assert {:ok, _} =
               set_delivery(p, :successful, %{
                 prior_evidence_id: unknown.evidence_id,
                 successful_at: ~U[2024-02-29 21:59:59.000000Z]
               })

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
    P805.with_credential_fixture(fn ->
      f = with_publisher(parties(seconds))
      c = approved(f, package())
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
          Map.put(f, :payer, paid.payer)
        )
      end)
    end)
  end
end
