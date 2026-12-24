if System.get_env("FP345_JOINT") == "1" do
  System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

  defmodule FP345Lab.Assessment do
    @moduledoc """
    Disposable bridge for the pinned FP-003 drafts. Resolve the approved
    candidate from the participant's own live attempt. No answers, labels,
    feedback or numerical scores are copied to a plan.
    """
    alias FP005Lab.WorkspaceStore
    alias NewYou.Temperament
    alias NewYou.Temperament.{Attempt, Candidate, SubmissionInput}
    alias SubmissionInput.NeutralResult

    def review(ctx, id, revision) do
      WorkspaceStore.run(ctx, :read, fn _, _ ->
        with {:ok, package, saved} <- load(ctx, id, revision) do
          SubmissionInput.review(package, saved.binding, saved.locale, revision, saved)
        end
      end)
    end

    def attach(ctx, version, id, revision) when is_integer(version) do
      WorkspaceStore.run(ctx, version, fn state, _ ->
        with true <- state.status in [:intake, :incomplete] and not is_nil(state.assessment),
             {:ok, package, saved} <- load(ctx, id, revision),
             {:ok, _} <-
               SubmissionInput.review(package, saved.binding, saved.locale, revision, saved),
             {:ok, score} <-
               SubmissionInput.score(package, saved.binding, saved.locale, revision, saved),
             %{pin: method, source_revision: ^revision} <- NeutralResult.project(score) do
          # Preserve only provenance, not a menu choice derived from a score.
          assessment = %{attempt: id, revision: revision, method: method, locale: saved.locale}

          {:ok, %{state | assessment: assessment}}
        else
          _ -> {:error, :denied}
        end
      end)
    end

    defp load(ctx, id, revision) do
      with {:ok, %{id: ^id, revision: ^revision} = saved} <-
             Temperament.resume_attempt(ctx.session, id),
           {:ok, %{purchase_id: purchase, recipient_id: subject}}
           when purchase == ctx.purchase_id and subject == ctx.subject <-
             Ash.get(Attempt, id, authorize?: false),
           {:ok, %{subject: package, digest: digest}} when digest == saved.binding.digest <-
             Ash.get(Candidate, saved.binding.id, authorize?: false) do
        {:ok, package, saved}
      else
        _ -> {:error, :denied}
      end
    end
  end

  defmodule FP345Lab.ConnectedTest do
    use ExUnit.Case, async: false
    import NewYou.CandidateFixtures
    alias NewYou.{FP004Lab, Temperament}
    alias NewYou.Commerce.{OfferFixtures, PaidFixtureBundle}
    alias NewYou.Privacy.SyntheticSuppression
    alias FP005Lab.{Demo, Receipt, Workspace, WorkspaceStore}
    alias FP345Lab.Assessment

    setup_all do
      Demo.migrate()
    end

    test "the complete expanded intake and AF review produce the same paid seven-day edition on replay" do
      journey(:scope_bundle_replay, :owner_bundle_replay, "af", fn ctx, attempt, paid, _ ->
        assert {:error, _} = Assessment.attach(ctx, 0, attempt.id, 0)
        assert {:error, _} = Workspace.command(ctx, :participant, 0, intake("a"))
        assert {:ok, first} = edit(ctx, attempt, 0, %{"q1" => "o2"})
        assert {:ok, ^first} = edit(ctx, attempt, 0, %{"q1" => "o2"})
        assert {:ok, ^first} = Temperament.resume_attempt(ctx.session, attempt.id)
        assert {:error, _} = Assessment.attach(ctx, 0, attempt.id, 1)
        assert {:error, _} = Temperament.resume_attempt(paid.payer.credentials, attempt.id)
        finish_answers(ctx, attempt, ["o2", "o1", "o3"])
        assert {:error, _} = Assessment.attach(ctx, 0, attempt.id, 3)

        assert {:error, _} =
                 Assessment.attach(%{ctx | session: paid.payer.credentials}, 0, attempt.id, 4)

        assert {:ok, rows} = Assessment.review(ctx, attempt.id, 4)
        assert Enum.map(rows, &elem(&1, 1)) == ["Twee", "Twee", "Een", "Drie"]
        assert {:ok, 1} = Assessment.attach(ctx, 0, attempt.id, 4)
        assert {:ok, 2} = Workspace.command(ctx, :participant, 1, intake("a"))
        assert {:ok, %{status: :incomplete, request: nil}} = Workspace.view(ctx, :participant)
        assert {:error, _} = command(ctx, 2, "generate")
        fill_health(ctx)
        assert {:ok, 3} = Workspace.command(ctx, :participant, 2, intake("a", "4"))

        assert {:ok, %{status: :complete, unresolved: []}} =
                 FP004Lab.progress(ctx.subject, ctx.health, :expanded)

        assert {:ok, %{request: request}} = Workspace.view(ctx, :participant)
        assert {:error, :denied} = command(ctx, 3, "refund")
        assert {:ok, 4} = command(ctx, 3, "generate")
        assert {:error, :stale} = command(ctx, 3, "generate")
        assert {:ok, %{days: days, status: :delivered}} = Workspace.view(ctx, :participant)
        assert length(days) == 7
        assert Enum.all?(days, &(length(&1.meals) == 4))
        assert {:ok, receipt} = Workspace.recover(ctx, request)
        assert {:ok, ^receipt} = Workspace.recover(ctx, request)
        edition = edition(ctx, receipt)

        assert Enum.map(edition.kj, & &1.recipe) ==
                 ~w(recipe-a recipe-b recipe-a recipe-b recipe-a recipe-b recipe-a)

        assert edition.provenance.assessment == %{
                 method: Map.take(attempt.binding, [:id, :version, :digest]),
                 revision: 4,
                 attempt: attempt.id
               }

        assert length(edition.shopping) == 10
        # Three B days contain two 90 g pear portions each; A days contain none.
        assert Enum.find(edition.shopping, &(&1.id == "pear")).grams == 3 * 2 * 90
        assert {:ok, 5} = command(ctx, 4, "switch_unit")
        assert {:ok, %{days: projected}} = Workspace.view(ctx, :participant)
        assert Enum.map(projected, & &1.energy) == Enum.map(edition.kcal, & &1.energy.value)
        assert {:ok, 6} = command(ctx, 5, "activate")
        assert {:ok, 7} = command(ctx, 6, "safety_update")
        assert {:error, :correction_required} = command(ctx, 7, "recheck")
        assert {:error, _} = Workspace.recover(ctx, request)
        assert {:ok, 8} = command(ctx, 7, "correct_observation")
        assert {:ok, 9} = command(ctx, 8, "recheck")
        assert {:ok, 10} = command(ctx, 9, "resume")
        assert {:ok, ^receipt} = Workspace.recover(ctx, request)
        assert {:ok, _} = edit(ctx, attempt, 4, {:feedback, true})
        assert {:error, _} = Workspace.recover(ctx, request)
        assert {:ok, %{days: []}} = Workspace.view(ctx, :participant)
        assert_receipts(ctx, 1)
      end)
    end

    test "a changed assessment fences a claimed generation and a fresh review restores eligibility" do
      journey(:scope_bundle_stale, :owner_bundle_stale, "en", fn ctx, a, _, f ->
        complete(ctx, a)
        fill_health(ctx)
        assert {:ok, 2} = Workspace.command(ctx, :participant, 1, intake("a"))
        worker = Ecto.UUID.generate()
        assert {:ok, 3} = Workspace.claim(ctx, 2, worker)
        assert {:ok, _} = edit(ctx, a, 4, %{"q1" => "o2"})
        assert {:error, _} = Workspace.finish_attempt(ctx, 3, worker, :compose)
        assert_receipts(ctx, 0)
        assert {:ok, 4} = Workspace.finish_attempt(ctx, 3, worker, :interrupted)
        assert {:ok, 5} = command(ctx, 4, "revise")
        assert {:error, _} = Workspace.command(ctx, :participant, 5, intake("a"))
        assert {:ok, 6} = Assessment.attach(ctx, 5, a.id, 5)
        assert {:ok, 7} = Workspace.command(ctx, :participant, 6, intake("a"))
        assert {:ok, 8} = command(ctx, 7, "generate")
        assert {:ok, %{days: [day | _], request: request}} = Workspace.view(ctx, :participant)
        assert length(day.meals) == 3
        assert {:ok, :withdrawn} = Temperament.withdraw_candidate(f.publisher, a.binding)
        # The owner rolls back the enclosing read when a pin has been withdrawn.
        assert {:error, :unavailable} = Workspace.view(ctx, :participant)
        assert {:error, :unavailable} = Workspace.recover(ctx, request)
        assert_receipts(ctx, 1)
      end)
    end

    test "review, wellness and conflicting exclusions never consume the Plan" do
      journey(:scope_bundle_exclusions, :owner_bundle_exclusions, "en", fn ctx, a, _, _ ->
        complete(ctx, a)
        fill_health(ctx, %{allergy: "present"})
        assert {:ok, 2} = Workspace.command(ctx, :participant, 1, intake("c"))
        assert {:error, _} = command(ctx, 2, "generate")
        assert {:error, _} = Workspace.command(ctx, :reviewer, 2, %{"action" => "return_intake"})
        assert {:ok, 3} = Workspace.command(ctx, :safety, 2, %{"action" => "return_intake"})
        assert {:ok, 4} = Workspace.command(ctx, :participant, 3, intake("b"))
        assert {:ok, %{status: :wellness, days: []}} = Workspace.view(ctx, :participant)
        assert {:error, _} = command(ctx, 4, "generate")
        assert {:error, :denied} = command(ctx, 4, "refund")
        assert {:ok, 5} = command(ctx, 4, "retain")

        assert {:ok, 6} =
                 Workspace.command(
                   ctx,
                   :participant,
                   5,
                   Map.put(intake("a"), "exclude", "yogurt")
                 )

        assert {:ok, 7} = command(ctx, 6, "generate")
        assert {:ok, %{status: :unfulfillable, days: []}} = Workspace.view(ctx, :participant)
        assert_receipts(ctx, 0)
        assert {:ok, 8} = command(ctx, 7, "revise")
        assert {:ok, 9} = Workspace.command(ctx, :participant, 8, intake("a"))
        assert {:ok, 10} = command(ctx, 9, "generate")
        assert {:ok, %{request: request}} = Workspace.view(ctx, :participant)
        assert {:ok, receipt} = Workspace.recover(ctx, request)
        edition = edition(ctx, receipt)
        assert Enum.all?(edition.kj, &(&1.recipe == "recipe-b"))
        refute Map.has_key?(edition.provenance.foods, "oats")
        assert_receipts(ctx, 1)
      end)
    end

    test "conditional intake remains incomplete until the active follow-up is answered" do
      journey(:scope_bundle_conditional, :owner_bundle_conditional, "en", fn ctx, a, _, _ ->
        complete(ctx, a)
        fill_health(ctx)
        trigger = Map.put(Demo.observation_input("present"), :field, :conditional_trigger)
        assert {:ok, event} = FP004Lab.save_intake(ctx.subject, ctx.health, trigger)
        assert {:ok, 2} = Workspace.command(ctx, :participant, 1, intake("a"))
        assert {:ok, %{status: :incomplete, request: nil}} = Workspace.view(ctx, :participant)

        detail =
          Map.merge(Demo.observation_input("negative"), %{
            field: :conditional_detail,
            activation_id: event.id
          })

        assert {:ok, _} = FP004Lab.save_intake(ctx.subject, ctx.health, detail)
        assert {:ok, 3} = Workspace.command(ctx, :participant, 2, intake("a"))
        assert {:ok, %{status: :ready}} = Workspace.view(ctx, :participant)

        assert :ok =
                 SyntheticSuppression.withdraw_attempts(
                   OfferFixtures.proof(%{scope: :withdraw_attempts, subject_id: ctx.subject})
                 )

        assert {:error, _} = command(ctx, 3, "generate")
        assert_receipts(ctx, 0)
      end)
    end

    if System.get_env("FP005_BROWSER") == "1" and System.get_env("FP005_CASE") == "browser_routes" do
      import Phoenix.ConnTest
      import Phoenix.LiveViewTest
      @endpoint NewYouWeb.Endpoint
      test "repeated signed-in LiveView saves feed the same mobile plan and safety journey" do
        journey(:scope_bundle_browser, :owner_bundle_browser, "en", fn ctx, a, _, _ ->
          for n <- 1..4 do
            conn =
              Plug.Test.init_test_session(build_conn(), %{
                identity_session_id: ctx.session.session_id,
                identity_token: ctx.session.token,
                identity_locale: "en"
              })

            assert {:ok, form_view, _} = live(conn, "/participant/en/assessment")
            assert has_element?(form_view, "#assessment-question-heading", "Question #{n} of 4")

            [choice | _] =
              form_view
              |> render()
              |> LazyHTML.from_document()
              |> LazyHTML.query("#assessment-question input[name=choice]")
              |> LazyHTML.attribute("value")

            form_view |> form("#assessment-question", choice: choice) |> render_submit()
            assert has_element?(form_view, "#assessment-save-status", "Your progress is saved.")
          end

          assert {:ok, 1} = Assessment.attach(ctx, 0, a.id, 4)
          fill_health(ctx)
          FP005Lab.Local.run(ctx)

          assert {:ok, %{status: :active, days: days, request: request}} =
                   Workspace.view(ctx, :participant)

          assert length(days) == 7
          assert {:ok, receipt} = Workspace.recover(ctx, request)
          assert edition(ctx, receipt).provenance.assessment.attempt == a.id
          assert_receipts(ctx, 1)
        end)
      end
    end

    test "refunding only the unused bundle Plan preserves the paid Assessment and its answers" do
      NewYou.Proof.P813HoldFixture.with_fixture(fn finance ->
        with_recipient(:scope_bundle_refund, :owner_bundle_refund, "en", fn ctx, a, paid, _ ->
          complete(ctx, a)
          fill_health(ctx)
          assert {:ok, before} = Temperament.resume_attempt(ctx.session, a.id)
          assert {:ok, 2} = Workspace.command(ctx, :participant, 1, intake("b"))
          payer = paid.payer.credentials
          stranger = OfferFixtures.verified_party()
          spoof = %{ctx.session | session_id: payer.session_id}
          assert {:error, _} = Workspace.view(%{ctx | session: payer}, :participant)
          assert {:error, :denied} = command(ctx, 2, "refund")

          for credentials <- [ctx.session, stranger.credentials, %{}, spoof] do
            assert {:error, :denied} = Workspace.request_bundle_refund(ctx, 2, credentials)
          end

          assert {:error, :denied} = command(ctx, 2, "acknowledge")
          after_window = System.system_time(:second) + 336 * 60 * 60 + 1
          assert {:error, :not_due} = Workspace.expire(ctx, 2, after_window)

          assert {:ok, %{version: 2, status: :wellness, deadline: nil} = view} =
                   Workspace.view(ctx, :participant)

          refute FP005Lab.Screens.render(Map.put(view, :token, "test")) =~ ~s(value="refund")
          assert {:ok, %{status: :none}} = Workspace.view(ctx, :commerce)
          assert {:ok, ^before} = Temperament.resume_attempt(ctx.session, a.id)
          assert {:ok, 3} = Workspace.request_bundle_refund(ctx, 2, payer)
          assert {:error, :denied} = Workspace.request_bundle_refund(ctx, 3, payer)
          assert {:ok, %{version: 3, status: :refund_pending}} = Workspace.view(ctx, :commerce)

          # HeldRight deliberately reports an unavailable source to a different recipient.
          for {wrong, refusal} <- [
                {%{ctx | session: payer}, :unavailable},
                {%{ctx | session: stranger.credentials}, :unavailable},
                {%{ctx | purchase_id: Ecto.UUID.generate()}, :denied},
                {%{ctx | correction: %{signature: <<>>}}, :denied}
              ] do
            assert {:error, ^refusal} = Workspace.view(wrong, :commerce)
            assert {:error, ^refusal} = Workspace.settle(wrong, 3)
          end

          assert {:error, :denied} = Workspace.settle(ctx, :read)
          assert {:error, _} = Workspace.settle(ctx, 3)
          assert {:ok, %{version: 3, status: :refund_pending}} = Workspace.view(ctx, :commerce)
          assert {:error, _} = command(ctx, 3, "generate")
          refund = approve_plan_refund(finance, paid)
          assert refund.amount_minor == paid.accepted.terms.components.plan.amount_minor
          assert :ok = PaidFixtureBundle.settle!(paid, refund)
          assert {:error, :denied} = command(ctx, 3, "generate")
          assert {:ok, 4} = Workspace.settle(ctx, 3)
          assert {:error, :stale} = Workspace.settle(ctx, 3)
          assert {:ok, %{status: :refunded}} = Workspace.view(ctx, :commerce)

          assert {:ok, effect} =
                   WorkspaceStore.commerce(ctx, :read, fn s, _ -> {:ok, s.refund} end)

          assert effect.component == :plan
          assert effect.effect == refund.id
          assert effect.amount_minor == refund.amount_minor

          assert %DateTime{} =
                   Ash.get!(NewYou.Commerce.FixtureRefund, refund.id, authorize?: false).acknowledged_at

          assert {:ok, ^before} = Temperament.resume_attempt(ctx.session, a.id)
          assert {:error, _} = command(ctx, 4, "generate")
          assert_receipts(ctx, 0)
        end)
      end)
    end

    defp approve_plan_refund(f, paid) do
      alias NewYou.Commerce
      alias NewYou.Identity.CommercialGrantFixture, as: Grants
      id = paid.accepted.purchase_id
      payer = paid.payer.account_id
      issuer = NewYou.Proof.P813HoldFixture.factor_member()
      approval = Grants.approve(id, payer, issuer, f.approver, :approve_finance_commercial_grant)
      Grants.step_up!(issuer)
      propose = Grants.issue!(issuer, approval, f.actor, :finance_correct_propose)
      check = Grants.issue!(issuer, approval, f.reviewer, :finance_correct_approve)
      apply_grant = Grants.issue!(issuer, approval, f.actor, :finance_correct_apply)
      maker = Grants.step_up!(f.actor)
      checker = Grants.step_up!(f.reviewer)
      :ok = NewYou.Privacy.allow_fixture_commercial_case(payer, id)

      assert {:ok, %{id: decision}} =
               Commerce.propose_fixture_commercial_correction(maker, propose.id, %{
                 purchase_id: id,
                 payment_id: paid.payment.id,
                 allocation: :plan,
                 amount_minor:
                   Commerce.OfferAdmission.accepted_component_minor(paid.accepted.terms, :plan),
                 reason: :unused_component
               })

      assert {:ok, %{state: :approved}} =
               Commerce.review_fixture_commercial_correction(
                 checker,
                 check.id,
                 decision,
                 :approve
               )

      assert {:ok, _} =
               Commerce.apply_fixture_commercial_correction(maker, apply_grant.id, decision)

      require Ash.Query

      Commerce.FixtureRefund
      |> Ash.Query.filter(payment_id == ^paid.payment.id and allocation == :plan)
      |> Ash.read_one!(authorize?: false)
    end

    defp journey(scope, owner, locale, fun) do
      NewYou.Proof.P805.with_credential_fixture(fn ->
        with_recipient(scope, owner, locale, fun)
      end)
    end

    defp with_recipient(scope, owner, locale, fun) do
      f = with_publisher(parties())
      seed = package()
      ids = ~w(q1 q2 q3 q4)

      subject =
        Enum.reduce(~w(questions en af), %{seed | "scored" => ids}, fn k, acc ->
          Map.put(acc, k, Map.new(ids, &{&1, seed[k]["q1"]}))
        end)

      binding = approved(f, subject)
      assert {:ok, ^binding} = Temperament.publish_candidate(f.publisher, binding)

      PaidFixtureBundle.with_paid_bundle(fn paid ->
        ctx = Demo.bundle(paid, scope, owner)

        :ok =
          SyntheticSuppression.allow_attempts(
            OfferFixtures.proof(%{scope: :allow_attempts, subject_id: ctx.subject})
          )

        request = %{
          purchase_id: ctx.purchase_id,
          author_id: f.author.id,
          binding: binding,
          locale: locale,
          operation_id: Ecto.UUID.generate()
        }

        assert {:ok, attempt} = Temperament.start_attempt(ctx.session, request)
        assert {:ok, ^attempt} = Temperament.start_attempt(ctx.session, request)
        fun.(ctx, attempt, paid, f)
      end)
    end

    defp fill_health(ctx, values \\ %{}) do
      for field <- FP004Lab.Intake.required(:expanded) -- [:meals] do
        input =
          Demo.observation_input(Map.get(values, field, "negative")) |> Map.put(:field, field)

        assert {:ok, _} = FP004Lab.save_intake(ctx.subject, ctx.health, input)
      end
    end

    defp edit(ctx, a, revision, change),
      do:
        Temperament.save_progress(ctx.session, a.id, %{
          binding: a.binding,
          locale: a.locale,
          revision: revision,
          change: change
        })

    defp finish_answers(ctx, a, choices) do
      for {option, n} <- Enum.with_index(choices, 2) do
        assert {:ok, _} = edit(ctx, a, n - 1, %{"q#{n}" => option})
      end
    end

    defp complete(ctx, a) do
      assert {:ok, _} = edit(ctx, a, 0, %{"q1" => "o1"})
      finish_answers(ctx, a, ~w(o1 o1 o2))
      assert {:ok, 1} = Assessment.attach(ctx, 0, a.id, 4)
    end

    defp intake(choice, meals \\ "3"),
      do: %{"action" => "intake", "choice" => choice, "meals" => meals}

    defp command(ctx, v, action),
      do: Workspace.command(ctx, :participant, v, %{"action" => action})

    defp edition(ctx, receipt) do
      assert {:ok, edition} =
               WorkspaceStore.run(ctx, :read, fn s, _ ->
                 {:ok, Map.fetch!(s.menus, receipt.plan)}
               end)

      edition
    end

    defp assert_receipts(ctx, count) do
      require Ash.Query

      assert {:ok, ^count} =
               Receipt
               |> Ash.Query.filter(right_id == ^ctx.health.right)
               |> Ash.count(authorize?: false)

      assert {:ok, ^count} =
               NewYou.Entitlements.LabFulfilment
               |> Ash.Query.filter(right_id == ^ctx.health.right)
               |> Ash.count(authorize?: false)
    end
  end
end
