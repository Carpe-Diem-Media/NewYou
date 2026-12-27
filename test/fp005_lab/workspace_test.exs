if System.get_env("FP005_WORKSPACE") == "1" do
  System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

  defmodule FP005Lab.WorkspaceTest do
    use ExUnit.Case, async: false
    alias FP005Lab.{Demo, Local, Workspace, WorkspaceStore}
    alias NewYou.Commerce.SyntheticCorrection
    alias NewYou.FP004Lab.HeldRight
    require Ash.Query

    setup_all do
      Demo.migrate()
    end

    @tag timeout: :infinity
    test "a paid participant uses the same published plan through reload, pause and withdrawal" do
      NewYou.Proof.P805.with_credential_fixture(fn ->
        ctx = Demo.start()

        case System.get_env("FP005_CASE") do
          "reassessments" ->
            repeat_assessment(ctx)
            retained_concern(ctx, 15)

          "routes" ->
            assert {:ok, 1} =
                     Workspace.command(ctx, :participant, 0, %{
                       "action" => "intake",
                       "choice" => "d",
                       "meals" => "4",
                       "stage" => "save"
                     })

            assert {:ok, %{status: :intake, draft: %{choice: "d", meals: "4"}}} =
                     Workspace.view(ctx, :participant)

            assert {:error, _} =
                     Workspace.command(ctx, :participant, 1, %{"action" => "generate"})

            assert {:ok, 2} =
                     Workspace.command(ctx, :participant, 1, %{
                       "action" => "intake",
                       "choice" => "d"
                     })

            assert {:ok, %{status: :incomplete, days: []}} = Workspace.view(ctx, :participant)
            assert {:error, _} = Workspace.command(ctx, :participant, 2, %{"action" => "refund"})

            assert {:ok, 3} =
                     Workspace.command(ctx, :participant, 2, %{
                       "action" => "intake",
                       "choice" => "c"
                     })

            assert {:ok, %{status: :professional_review, days: []}} =
                     Workspace.view(ctx, :participant)

            assert {:error, _} =
                     Workspace.command(ctx, :participant, 3, %{
                       "action" => "intake",
                       "choice" => "a"
                     })

            assert {:error, _} =
                     Workspace.command(ctx, :reviewer, 3, %{"action" => "return_intake"})

            assert {:ok, %{pending: true}} = Workspace.view(ctx, :safety)
            assert {:ok, 4} = Workspace.command(ctx, :safety, 3, %{"action" => "return_intake"})

            assert {:error, _} =
                     Workspace.command(ctx, :participant, 4, %{"action" => "generate"})

            assert {:ok, 0} = Ash.count(NewYou.Entitlements.LabFulfilment, authorize?: false)

            assert {:ok, 5} =
                     Workspace.command(ctx, :participant, 4, %{
                       "action" => "intake",
                       "choice" => "a",
                       "meals" => "4"
                     })

            assert {:ok, 6} = Workspace.command(ctx, :participant, 5, %{"action" => "generate"})
            assert {:ok, %{days: days}} = Workspace.view(ctx, :participant)
            assert Enum.all?(days, &(length(&1.meals) == 4))
            assert {:ok, 7} = Workspace.command(ctx, :participant, 6, %{"action" => "activate"})

            concern = %{"action" => "progress", "rating" => "concern"}
            assert {:ok, before_check} = NewYou.FP004Lab.history(ctx.subject, ctx.health)

            assert {:error, :invalid_entry} =
                     Workspace.command(
                       ctx,
                       :participant,
                       7,
                       Map.put(concern, "period", "invalid")
                     )

            assert {:ok, ^before_check} = NewYou.FP004Lab.history(ctx.subject, ctx.health)

            assert {:ok, %{status: :active, entries: 0, version: 7}} =
                     Workspace.view(ctx, :participant)

            assert {:ok, 8} = Workspace.command(ctx, :participant, 7, concern)
            assert {:ok, after_check} = NewYou.FP004Lab.history(ctx.subject, ctx.health)
            assert length(after_check) == length(before_check) + 1
            assert Enum.count(after_check, &(&1.value == "synthetic-b")) == 1
            event = Enum.find(after_check, &(&1.value == "synthetic-b"))

            assert {:ok, {entries, facts}} =
                     FP005Lab.WorkspaceStore.run(ctx, :read, fn state, _ ->
                       {:ok, {state.lifecycle.library.entries, state.facts}}
                     end)

            assert [%{health_receipt: receipt}] = Map.values(entries)
            assert receipt == event.id
            assert Enum.any?(facts, &(&1.kind == :action and &1.version == 8 and &1.receipt_id))
            assert {:error, :stale} = Workspace.command(ctx, :participant, 7, concern)

            assert {:ok, %{status: :safety_hold, days: [], entries: 0}} =
                     Workspace.view(ctx, :participant)

            assert {:error, _} = Workspace.command(ctx, :participant, 8, %{"action" => "resume"})

            assert {:ok, 9} =
                     Workspace.command(ctx, :participant, 8, %{"action" => "correct_observation"})

            assert {:ok, 10} = Workspace.command(ctx, :participant, 9, %{"action" => "recheck"})
            assert {:ok, %{status: :paused, entries: 1}} = Workspace.view(ctx, :participant)
            assert {:ok, 11} = Workspace.command(ctx, :participant, 10, %{"action" => "resume"})
            assert {:ok, 12} = Workspace.command(ctx, :participant, 11, %{"action" => "reassess"})

            assert {:ok, 13} =
                     Workspace.command(ctx, :participant, 12, %{"action" => "regenerate"})

            assert {:ok, 14} =
                     Workspace.command(ctx, :participant, 13, %{
                       "action" => "progress",
                       "rating" => "good"
                     })

            assert {:ok, %{entries: 2, request: request}} = Workspace.view(ctx, :participant)

            assert :ok =
                     NewYou.FP004Lab.withdraw(ctx.subject, ctx.health_owner, ctx.health.purpose)

            assert {:error, _} = Workspace.recover(ctx, request)
            assert {:error, _} = Workspace.usage(ctx)
            assert {:ok, %{days: [], entries: 0}} = Workspace.view(ctx, :participant)

          "publication" ->
            assert {:ok, 1} =
                     Workspace.command(ctx, :participant, 0, %{
                       "action" => "intake",
                       "choice" => "a"
                     })

            assert {:ok, 2} = Workspace.command(ctx, :participant, 1, %{"action" => "generate"})
            assert {:ok, %{request: request}} = Workspace.view(ctx, :participant)
            assert {:ok, original} = Workspace.recover(ctx, request)
            assert {:ok, 3} = Workspace.command(ctx, :publisher, 2, %{"action" => "revoke_media"})
            assert {:ok, %{status: :withdrawn, days: []}} = Workspace.view(ctx, :participant)

            assert {:error, _} =
                     Workspace.command(ctx, :participant, 3, %{"action" => "activate"})

            assert {:ok, 4} =
                     Workspace.command(ctx, :publisher, 3, %{"action" => "restore_media"})

            assert {:ok, %{status: :delivered}} = Workspace.view(ctx, :participant)
            wrong = put_in(ctx.staff.reviewer, ctx.staff.editor)
            assert {:error, :denied} = Workspace.view(wrong, :reviewer)

            assert {:error, :denied} =
                     Workspace.command(wrong, :reviewer, 4, %{"action" => "revoke_af"})

            assert {:ok, 5} = Workspace.command(ctx, :reviewer, 4, %{"action" => "revoke_af"})
            assert {:ok, %{status: :withdrawn, days: []}} = Workspace.view(ctx, :participant)
            assert {:ok, 6} = Workspace.command(ctx, :reviewer, 5, %{"action" => "approve_af"})

            assert {:ok, 7} =
                     Workspace.command(ctx, :editor, 6, %{
                       "action" => "save",
                       "en" => "Updated",
                       "af" => "Bygewerk"
                     })

            assert {:ok, 8} = Workspace.command(ctx, :reviewer, 7, %{"action" => "approve_en"})
            assert {:ok, 9} = Workspace.command(ctx, :reviewer, 8, %{"action" => "approve_af"})
            assert {:ok, 10} = Workspace.command(ctx, :publisher, 9, %{"action" => "correct"})
            assert {:ok, %{status: :withdrawn, days: []}} = Workspace.view(ctx, :participant)
            release(ctx, 10, "correct", "Third", "Derde")

            assert {:ok, %{status: :withdrawn, days: [], repair: true}} =
                     Workspace.view(ctx, :participant)

            assert {:ok, 15} = Workspace.command(ctx, :participant, 14, %{"action" => "repair"})

            assert {:ok, %{title: "Third", history_count: 2, previous: [], credit: nil}} =
                     Workspace.view(ctx, :participant)

            release(ctx, 15, "correct", "Fourth", "Vierde")
            release(ctx, 19, "publish", "Fifth", "Vyfde")
            assert {:ok, %{repair: true}} = Workspace.view(ctx, :participant)
            assert {:ok, 24} = Workspace.command(ctx, :participant, 23, %{"action" => "repair"})

            assert {:error, :stale} =
                     Workspace.command(ctx, :participant, 23, %{"action" => "repair"})

            assert {:ok, %{title: "Fourth", history_count: 3, previous: [], credit: nil}} =
                     Workspace.view(ctx, :participant)

            assert {:ok, 25} = Workspace.command(ctx, :participant, 24, %{"action" => "activate"})
            assert {:ok, 26} = Workspace.command(ctx, :participant, 25, %{"action" => "reassess"})
            release(ctx, 26, "publish", "Sixth", "Sesde")
            assert {:ok, 31} = Workspace.command(ctx, :publisher, 30, %{"action" => "withdraw"})

            assert {:ok, %{title: "Fourth", days: [_ | _], request: ^request}} =
                     Workspace.view(ctx, :participant)

            assert {:ok, ^original} = Workspace.recover(ctx, request)
            assert {:ok, _} = Workspace.usage(ctx)

            assert {:error, :denied} =
                     Workspace.command(ctx, :participant, 31, %{"action" => "regenerate"})

            assert {:ok, 32} = Workspace.command(ctx, :participant, 31, %{"action" => "pause"})

            assert {:ok, 33} =
                     Workspace.command(ctx, :reviewer, 32, %{
                       "action" => "revoke_en",
                       "target" => "shared-4"
                     })

            assert {:ok, %{status: :withdrawn, days: []}} = Workspace.view(ctx, :participant)
            assert {:error, :denied} = Workspace.recover(ctx, request)
            assert {:ok, 1} = Ash.count(NewYou.Entitlements.LabFulfilment, authorize?: false)

          "fulfilment" ->
            assert {:ok, 1} =
                     Workspace.command(ctx, :participant, 0, %{
                       "action" => "intake",
                       "choice" => "a"
                     })

            assert {:error, _} =
                     Workspace.view(%{ctx | purchase_id: Ecto.UUID.generate()}, :participant)

            assert {:ok, %{request: request}} = Workspace.view(ctx, :participant)
            assert {:error, :denied} = Workspace.recover(ctx, request)

            generate = fn ->
              Workspace.command(ctx, :participant, 1, %{"action" => "generate"})
            end

            rollback =
              Ash.DataLayer.transaction(
                FP005Lab.WorkspaceStore,
                fn ->
                  assert {:ok, 2} = generate.()

                  assert {:ok, 1} =
                           Ash.count(NewYou.Entitlements.LabFulfilment, authorize?: false)

                  {:error, :disconnect}
                end,
                nil,
                %{type: :custom, metadata: %{}},
                rollback_on_error?: true
              )

            assert {:error, :disconnect} = rollback
            assert {:ok, 0} = Ash.count(FP005Lab.Receipt, authorize?: false)
            assert {:ok, 0} = Ash.count(NewYou.Entitlements.LabFulfilment, authorize?: false)

            assert {:ok, %{version: 1, status: :ready, days: []}} =
                     Workspace.view(ctx, :participant)

            assert {{:ok, 2}, {:error, :stale}} =
                     NewYou.FP004Lab.OrderedRace.run(FP005Lab.WorkspaceStore, generate, generate)

            assert {:ok, %{request_id: ^request, receipt_id: receipt, plan: plan} = recovered} =
                     Task.async(fn -> Workspace.recover(ctx, request) end) |> Task.await()

            assert is_binary(receipt) and is_binary(plan)
            assert {:ok, ^recovered} = Workspace.recover(ctx, request)
            assert {:error, :denied} = Workspace.recover(ctx, Ecto.UUID.generate())
            assert {:ok, 1} = Ash.count(NewYou.Entitlements.LabFulfilment, authorize?: false)
            assert {:ok, 1} = Ash.count(FP005Lab.Receipt, authorize?: false)
            assert {:ok, 3} = Workspace.command(ctx, :publisher, 2, %{"action" => "withdraw"})
            assert {:error, :denied} = Workspace.recover(ctx, request)

          "purchase_delivery_refund" ->
            second = Demo.second_purchase()
            refute ctx.subject == second.subject

            assert {:ok, 1} =
                     Workspace.command(ctx, :participant, 0, %{
                       "action" => "intake",
                       "choice" => "a"
                     })

            assert {:ok, 2} = Workspace.command(ctx, :participant, 1, %{"action" => "generate"})

            assert {:ok, 1} =
                     Workspace.command(second, :participant, 0, %{
                       "action" => "intake",
                       "choice" => "b"
                     })

            assert {:ok, 2} = Workspace.command(second, :participant, 1, %{"action" => "refund"})
            assert {:error, _} = Workspace.view(%{ctx | session: second.session}, :participant)
            assert {:error, _} = Workspace.view(%{ctx | health: second.health}, :participant)
            assert {:error, :denied} = Workspace.settle(%{second | correction: ctx.correction}, 2)

            assert {:ok, %{status: :refund_pending, version: 2}} =
                     Workspace.view(second, :participant)

            assert {:ok, _} = Workspace.settle(second, 2)

            assert {:ok, :closed} =
                     NewYou.FP004Lab.HeldRight.observe(second.session, second.grant)

            assert {:ok, :held} = NewYou.FP004Lab.HeldRight.observe(ctx.session, ctx.grant)
            assert {:ok, %{status: :delivered, days: days}} = Workspace.view(ctx, :participant)
            assert length(days) == 7
            assert {:ok, 3} = Workspace.command(ctx, :participant, 2, %{"action" => "activate"})

          race when race in ["race", "refund_race"] ->
            assert {:ok, 1} =
                     Workspace.command(ctx, :participant, 0, %{
                       "action" => "intake",
                       "choice" => "a"
                     })

            generate = fn ->
              Workspace.command(ctx, :participant, 1, %{"action" => "generate"})
            end

            refund = fn -> Workspace.command(ctx, :participant, 1, %{"action" => "refund"}) end

            {first, second} = if race == "race", do: {generate, refund}, else: {refund, generate}

            assert {{:ok, 2}, {:error, :stale}} =
                     NewYou.FP004Lab.OrderedRace.run(FP005Lab.WorkspaceStore, first, second)

            if race == "race" do
              assert {:ok, %{status: :delivered, history_count: 1}} =
                       Workspace.view(ctx, :participant)

              assert {:ok, %{deliveries: 1, attempts: 1}} = Workspace.usage(ctx)
            else
              assert {:ok, %{status: :refund_pending, days: []}} =
                       Workspace.view(ctx, :participant)

              assert {:ok, 0} = Ash.count(FP005Lab.Receipt, authorize?: false)
              assert {:ok, _} = Workspace.settle(ctx, 2)
              assert {:ok, :closed} = NewYou.FP004Lab.HeldRight.observe(ctx.session, ctx.grant)

              assert {:error, _} =
                       Workspace.command(ctx, :participant, 4, %{"action" => "generate"})

              assert {:ok, %{status: :refunded, days: []}} = Workspace.view(ctx, :participant)
            end

          "expiry" ->
            assert {:ok, 1} =
                     Workspace.command(ctx, :participant, 0, %{
                       "action" => "intake",
                       "choice" => "b"
                     })

            assert {:ok, %{deadline: nil}} = Workspace.view(ctx, :participant)

            assert {:ok, 2} =
                     Workspace.command(ctx, :participant, 1, %{"action" => "acknowledge"})

            assert {:ok, %{deadline: deadline}} = Workspace.view(ctx, :participant)
            assert is_integer(deadline)

            assert {:ok, 3} =
                     Workspace.command(ctx, :participant, 2, %{"action" => "acknowledge"})

            assert {:ok, %{deadline: ^deadline}} = Workspace.view(ctx, :participant)
            assert {:error, :not_due} = Workspace.expire(ctx, 3, deadline - 1)
            assert {:ok, 4} = Workspace.expire(ctx, 3, deadline)
            assert {:error, _} = Workspace.command(ctx, :participant, 4, %{"action" => "retain"})
            assert {:ok, _} = Workspace.settle(ctx, 4)
            assert {:ok, :closed} = NewYou.FP004Lab.HeldRight.observe(ctx.session, ctx.grant)

          "usage" ->
            assert {:ok, 1} =
                     Workspace.command(ctx, :participant, 0, %{
                       "action" => "intake",
                       "choice" => "a"
                     })

            assert {:ok, 2} = Workspace.command(ctx, :participant, 1, %{"action" => "generate"})
            assert {:ok, %{numerator: 0, denominator: 1}} = Workspace.usage(ctx)
            assert {:ok, 3} = Workspace.command(ctx, :participant, 2, %{"action" => "activate"})

            for {period, v} <- Enum.with_index(["daily", "weekly", "weekly"], 3) do
              assert {:ok, _} =
                       Workspace.command(ctx, :participant, v, %{
                         "action" => "progress",
                         "period" => period,
                         "rating" => "good"
                       })
            end

            assert {:ok, %{entries: 2}} = Workspace.view(ctx, :participant)
            assert {:ok, summary} = Workspace.usage(ctx)

            assert summary == %{
                     definition: 1,
                     numerator: 1,
                     denominator: 1,
                     attempts: 1,
                     deliveries: 1,
                     actions: 2
                   }

            assert {:error, _} = Workspace.usage(%{ctx | subject: Ecto.UUID.generate()})

          "replacement_paused" ->
            check_replacement(ctx, ~w(intake generate activate pause), :paused, "resume")

          "replacement_delivered" ->
            check_replacement(ctx, ~w(intake generate), :delivered, "activate")

          "replacement_usage" ->
            for {action, v} <-
                  Enum.with_index(~w(intake generate activate progress reassess regenerate)) do
              assert {:ok, _} =
                       Workspace.command(ctx, :participant, v, %{
                         "action" => action,
                         "choice" => "a",
                         "rating" => "good"
                       })
            end

            assert {:ok, %{history_count: 2, entries: 1}} = Workspace.view(ctx, :participant)
            assert {:ok, %{actions: 1, numerator: 1, denominator: 1}} = Workspace.usage(ctx)

            weekly = %{"action" => "progress", "period" => "weekly", "rating" => "good"}
            assert {:ok, 7} = Workspace.command(ctx, :participant, 6, weekly)

            assert {:ok, %{actions: 1, numerator: :unknown, denominator: :unknown} = report} =
                     Workspace.usage(ctx)

            observations = fn ->
              FP005Lab.WorkspaceStore.run(ctx, :read, fn state, _ ->
                FP005Lab.Evidence.export(state.facts, true, &{:ok, &1})
              end)
            end

            assert {:ok, %{actions: [_], unknown: [_]} = before_replay} = observations.()
            assert {:ok, 8} = Workspace.command(ctx, :participant, 7, weekly)
            assert {:ok, ^before_replay} = observations.()
            assert {:ok, ^report} = Workspace.usage(ctx)
            assert {:ok, %{entries: 2}} = Workspace.view(ctx, :participant)

          "edition" ->
            assert {:ok, 1} =
                     Workspace.command(ctx, :participant, 0, %{
                       "action" => "intake",
                       "choice" => "a"
                     })

            assert {:ok, 2} = Workspace.command(ctx, :participant, 1, %{"action" => "generate"})
            assert {:ok, %{days: days, title: title}} = Workspace.view(ctx, :participant)
            assert length(days) == 7

            assert {:ok, 3} =
                     Workspace.command(ctx, :editor, 2, %{
                       "action" => "save",
                       "en" => "Later edition",
                       "af" => "Latere uitgawe"
                     })

            assert {:ok, 4} = Workspace.command(ctx, :reviewer, 3, %{"action" => "approve_en"})
            assert {:ok, 5} = Workspace.command(ctx, :reviewer, 4, %{"action" => "approve_af"})
            assert {:ok, 6} = Workspace.command(ctx, :publisher, 5, %{"action" => "publish"})
            assert {:ok, 7} = Workspace.command(ctx, :participant, 6, %{"action" => "reassess"})
            assert {:ok, 8} = Workspace.command(ctx, :publisher, 7, %{"action" => "withdraw"})

            assert {:ok, %{status: :delivered, days: ^days, title: ^title, published: false}} =
                     Workspace.view(ctx, :participant)

            assert {:error, :denied} =
                     Workspace.command(ctx, :participant, 8, %{"action" => "regenerate"})

            assert {:ok, 9} = Workspace.command(ctx, :participant, 8, %{"action" => "activate"})

            assert {:ok, %{status: :active, days: ^days, title: ^title}} =
                     Workspace.view(ctx, :participant)

            assert {:ok, %{numerator: 0, denominator: 1}} = Workspace.usage(ctx)

            assert {:ok, 10} =
                     Workspace.command(ctx, :participant, 9, %{
                       "action" => "progress",
                       "rating" => "good"
                     })

            assert {:ok, %{actions: 1, numerator: 1, denominator: 1}} = Workspace.usage(ctx)

          "recovery" ->
            recover_safety(ctx)

          "scoped_recovery" ->
            isolate_recovery(ctx, Demo.second_purchase())

          "purchases" ->
            isolate_purchases(ctx, Demo.second_purchase())

          "interruption" ->
            recover_settlement(ctx)

          "refund" ->
            assert {:ok, 1} =
                     Workspace.command(ctx, :participant, 0, %{
                       "action" => "intake",
                       "choice" => "b"
                     })

            assert {:ok, %{status: :wellness}} = Workspace.view(ctx, :participant)
            assert {:ok, 2} = Workspace.command(ctx, :participant, 1, %{"action" => "refund"})
            assert {:ok, %{status: :refund_pending}} = Workspace.view(ctx, :participant)

            assert {:error, _} =
                     Workspace.command(ctx, :participant, 2, %{"action" => "generate"})

            assert {:ok, _} = Workspace.settle(ctx, 2)
            assert {:ok, %{status: :refunded, days: []}} = Workspace.view(ctx, :participant)
            assert {:ok, :closed} = NewYou.FP004Lab.HeldRight.observe(ctx.session, ctx.grant)
            assert {:error, :stale} = Workspace.settle(ctx, 2)

          "health" ->
            assert {:ok, 1} =
                     Workspace.command(ctx, :participant, 0, %{
                       "action" => "intake",
                       "choice" => "a"
                     })

            {:ok, _} =
              NewYou.FP004Lab.write(
                ctx.subject,
                ctx.health,
                Demo.observation_input("synthetic-b")
              )

            assert {:error, _} =
                     Workspace.command(ctx, :participant, 1, %{"action" => "generate"})

            assert {:ok, :held} = NewYou.FP004Lab.HeldRight.observe(ctx.session, ctx.grant)

          _ ->
            exercise(ctx)
        end
      end)
    end

    # All operations are ordinary consecutive TEST requests with fictional choices.
    # Inspect owner receipts, not the participant's screen label, for freshness.
    defp repeat_assessment(ctx) do
      submit = fn version, choice ->
        Workspace.command(ctx, :participant, version, %{"action" => "intake", "choice" => choice})
      end

      assert {:ok, 1} = submit.(0, "d")
      assert {:ok, 2} = submit.(1, "c")
      assert {:ok, 3} = Workspace.command(ctx, :safety, 2, %{"action" => "return_intake"})
      assert {:ok, 4} = submit.(3, "d")
      assert {:ok, %{status: :incomplete}} = Workspace.view(ctx, :participant)
      assert {:ok, 5} = submit.(4, "a")
      assert {:ok, 6} = Workspace.command(ctx, :participant, 5, %{"action" => "generate"})
      assert {:ok, 7} = Workspace.command(ctx, :participant, 6, %{"action" => "activate"})

      for {v, period, count} <- [{7, "daily", 1}, {11, "weekly", 2}] do
        assert {:ok, %{status: :active, safety_update: true}} = Workspace.view(ctx, :participant)

        assert {:ok, concern} =
                 Workspace.command(ctx, :participant, v, %{
                   "action" => "progress",
                   "rating" => "concern",
                   "period" => period
                 })

        assert {:ok, %{status: :safety_hold, corrected: false}} =
                 Workspace.view(ctx, :participant)

        assert {:error, :correction_required} =
                 Workspace.command(ctx, :participant, concern, %{"action" => "recheck"})

        assert {:ok, corrected} =
                 Workspace.command(ctx, :participant, concern, %{
                   "action" => "correct_observation"
                 })

        assert {:ok, checked} =
                 Workspace.command(ctx, :participant, corrected, %{"action" => "recheck"})

        assert {:ok, %{status: :paused, entries: ^count}} = Workspace.view(ctx, :participant)

        assert {:ok, resumed} =
                 Workspace.command(ctx, :participant, checked, %{"action" => "resume"})

        assert resumed == v + 4
      end

      assert {:ok, rows} = NewYou.FP004Lab.Protocol.history(ctx.scope, ctx.owner)

      assert Enum.frequencies_by(rows, &{&1.version, &1.fixture_case}) ==
               %{{1, :d} => 2, {1, :c} => 1, {1, :a} => 1, {2, :a} => 2}

      assert length(Enum.uniq_by(rows, & &1.id)) == 6
      assert length(Enum.uniq_by(rows, & &1.review_operation)) == 6
    end

    # The safety hold and fresh decision apply to a corrected purchase that
    # remains usable after a different edition is published and withdrawn.
    defp retained_concern(ctx, version) do
      act = fn role, v, params ->
        assert {:ok, next} = Workspace.command(ctx, role, v, params)
        next
      end

      release(ctx, version, "correct", "Corrected", "Reggestel")
      assert {:ok, %{status: :withdrawn, repair: true}} = Workspace.view(ctx, :participant)
      repaired = act.(:participant, version + 4, %{"action" => "repair"})
      release(ctx, repaired, "publish", "Unrelated", "Onverwant")
      withdrawn = act.(:publisher, repaired + 4, %{"action" => "withdraw"})

      assert {:ok, %{status: :active, title: "Corrected", entries: 2}} =
               Workspace.view(ctx, :participant)

      held = act.(:participant, withdrawn, %{"action" => "progress", "rating" => "concern"})
      assert {:ok, %{status: :safety_hold, days: []}} = Workspace.view(ctx, :participant)

      assert {:error, :denied} =
               Workspace.command(ctx, :participant, held, %{"action" => "resume"})

      corrected = act.(:participant, held, %{"action" => "correct_observation"})
      checked = act.(:participant, corrected, %{"action" => "recheck"})
      assert {:ok, %{status: :paused, entries: 3}} = Workspace.view(ctx, :participant)
      resumed = act.(:participant, checked, %{"action" => "resume"})

      assert {:ok, %{status: :active, title: "Corrected", days: days, history_count: 2}} =
               Workspace.view(ctx, :participant)

      assert length(days) == 7
      assert {:ok, rows} = NewYou.FP004Lab.Protocol.history(ctx.scope, ctx.owner)
      assert Enum.count(rows, &(&1.version == 2 and &1.fixture_case == :a)) == 3
      assert length(Enum.uniq_by(rows, & &1.review_operation)) == 7

      revoked = act.(:publisher, resumed, %{"action" => "withdraw", "target" => "shared-2"})
      assert {:ok, %{status: :withdrawn}} = Workspace.view(ctx, :participant)
      assert {:ok, before_events} = NewYou.FP004Lab.history(ctx.subject, ctx.health)

      entries = fn ->
        FP005Lab.WorkspaceStore.run(ctx, :read, fn state, _ ->
          {:ok, state.lifecycle.library.entries}
        end)
      end

      assert {:ok, before_entries} = entries.()
      concern = %{"action" => "progress", "rating" => "concern"}
      assert {:error, :denied} = Workspace.command(ctx, :participant, revoked, concern)
      assert {:ok, ^before_events} = NewYou.FP004Lab.history(ctx.subject, ctx.health)
      assert {:ok, ^before_entries} = entries.()
    end

    defp release(ctx, version, action, en, af) do
      assert {:ok, saved} =
               Workspace.command(ctx, :editor, version, %{
                 "action" => "save",
                 "en" => en,
                 "af" => af
               })

      assert {:ok, reviewed} =
               Workspace.command(ctx, :reviewer, saved, %{"action" => "approve_en"})

      assert {:ok, approved} =
               Workspace.command(ctx, :reviewer, reviewed, %{"action" => "approve_af"})

      assert {:ok, _} = Workspace.command(ctx, :publisher, approved, %{"action" => action})
    end

    defp recover_safety(ctx) do
      assert {:ok, 1} =
               Workspace.command(ctx, :participant, 0, %{
                 "action" => "intake",
                 "choice" => "a"
               })

      assert {:ok, 2} = Workspace.command(ctx, :participant, 1, %{"action" => "revise"})

      assert {:ok, 3} =
               Workspace.command(ctx, :participant, 2, %{
                 "action" => "intake",
                 "choice" => "a",
                 "exclude" => "oats"
               })

      assert {:error, :stale} =
               Workspace.command(ctx, :participant, 1, %{"action" => "generate"})

      assert {:ok, 4} = Workspace.command(ctx, :participant, 3, %{"action" => "generate"})
      assert {:ok, %{days: days}} = Workspace.view(ctx, :participant)
      refute Enum.any?(days, fn d -> "Oats and apple" in d.meals end)
      assert {:ok, 5} = Workspace.command(ctx, :participant, 4, %{"action" => "activate"})

      assert {:ok, 6} =
               Workspace.command(ctx, :participant, 5, %{"action" => "safety_update"})

      assert {:ok, %{status: :safety_hold, days: [], request: original}} =
               Workspace.view(ctx, :participant)

      assert {:error, :denied} = Workspace.recover(ctx, original)
      assert {:error, :denied} = Workspace.usage(ctx)
      assert {:error, _} = Workspace.command(ctx, :participant, 6, %{"action" => "resume"})

      assert {:error, :correction_required} =
               Workspace.command(ctx, :participant, 6, %{"action" => "recheck"})

      assert {:error, :denied} =
               Workspace.command(ctx, :participant, 6, %{"action" => "refund"})

      assert {:ok, 7} =
               Workspace.command(ctx, :participant, 6, %{"action" => "correct_observation"})

      assert {:ok, 8} = Workspace.command(ctx, :participant, 7, %{"action" => "recheck"})
      assert {:ok, %{status: :paused}} = Workspace.view(ctx, :participant)
      assert {:ok, 9} = Workspace.command(ctx, :participant, 8, %{"action" => "resume"})
    end

    # Recovery may advance only the protocol scope owned by its own purchase.
    defp isolate_recovery(ctx, other) do
      refute {ctx.scope, ctx.owner} == {other.scope, other.owner}

      assert {:ok, 1} =
               Workspace.command(ctx, :participant, 0, %{"action" => "intake", "choice" => "a"})

      assert {:ok, 2} = Workspace.command(ctx, :participant, 1, %{"action" => "generate"})
      assert {:ok, %{status: :delivered} = untouched} = Workspace.view(ctx, :participant)

      assert {:ok, %{numerator: 0, denominator: 1} = usage} = Workspace.usage(ctx)

      recover_safety(other)

      assert {:ok, %{deliveries: 1, actions: 0}} = Workspace.usage(other)
      assert {:ok, ^usage} = Workspace.usage(ctx)
      assert {:ok, ^untouched} = Workspace.view(ctx, :participant)
      assert {:ok, 3} = Workspace.command(ctx, :participant, 2, %{"action" => "activate"})
    end

    defp request_refund(ctx) do
      assert {:ok, 1} =
               Workspace.command(ctx, :participant, 0, %{"action" => "intake", "choice" => "b"})

      assert {:ok, 2} = Workspace.command(ctx, :participant, 1, %{"action" => "refund"})
    end

    defp isolate_purchases(ctx, other) do
      refute ctx.purchase_id == other.purchase_id
      refute ctx.health.right == other.health.right
      request_refund(ctx)
      assert {:ok, pending} = Workspace.view(ctx, :participant)
      assert {:ok, untouched} = Workspace.view(other, :participant)

      for role <- [:participant, :editor] do
        assert {:error, _} = Workspace.command(ctx, role, 2, %{"action" => "settle"})
      end

      assert {:error, :denied} = Workspace.settle(%{ctx | correction: other.correction}, 2)
      assert {:ok, ^pending} = Workspace.view(ctx, :participant)
      assert {:ok, ^untouched} = Workspace.view(other, :participant)

      for purchase <- [ctx, other] do
        assert {:ok, :held} = HeldRight.observe(purchase.session, purchase.grant)
        assert effects(purchase) == []
      end

      assert {:ok, 4} = Workspace.settle(ctx, 2)
      assert {:error, _} = Workspace.settle(ctx, 4)
      assert {:ok, :closed} = HeldRight.observe(ctx.session, ctx.grant)
      assert [%{acknowledged_at: at, amount_minor: 39_900}] = effects(ctx)
      refute is_nil(at)
      assert {:ok, :held} = HeldRight.observe(other.session, other.grant)
      assert {:ok, ^untouched} = Workspace.view(other, :participant)
      assert effects(other) == []
    end

    defp recover_settlement(ctx) do
      request_refund(ctx)
      stale_form = commerce(ctx, :get)

      assert {:ok, %{status: :refund_pending, version: 2} = requested} =
               Workspace.view(ctx, :commerce)

      denied = commerce(ctx, :post, "invalid")
      assert {denied.status, denied.resp_body} == {403, ""}
      assert {:ok, ^requested} = Workspace.view(ctx, :commerce)
      assert effects(ctx) == []

      # Commerce has no form before the refund request, so another tab advances the version.
      assert {:ok, 3} = Workspace.command(ctx, :participant, 2, %{"action" => "switch_locale"})

      rejected = commerce(ctx, :post, token(stale_form))
      assert rejected.status == 409
      assert rejected.resp_body =~ "Changes weren’t saved."
      assert rejected.resp_body =~ "Nie gestoor nie."
      assert {:ok, %{status: :refund_pending, version: 3}} = Workspace.view(ctx, :commerce)
      assert {:ok, :held} = HeldRight.observe(ctx.session, ctx.grant)
      assert effects(ctx) == []

      form = commerce(ctx, :get)
      interrupted = commerce(Map.put(ctx, :interrupt_after_prepare, true), :post, token(form))
      assert interrupted.status == 503
      assert interrupted.resp_body =~ "Settlement could not be confirmed."
      assert interrupted.resp_body =~ "Afhandeling kon nie bevestig word nie."
      assert interrupted.resp_body =~ ~s(href="/")
      refute interrupted.resp_body =~ "<form"
      refute interrupted.resp_body =~ "token"
      refute interrupted.resp_body =~ ctx.purchase_id
      refute interrupted.resp_body =~ "delivery_unavailable"
      refute interrupted.resp_body =~ "Changes weren’t saved."
      refute interrupted.resp_body =~ "Nie gestoor nie."

      assert [%{id: id, acknowledged_at: nil}] = effects(ctx)
      assert {:ok, %{status: :settling, version: 4}} = Workspace.view(ctx, :commerce)
      pending = commerce(ctx, :get)
      assert pending.resp_body =~ "Reconcile the pending correction"
      assert commerce(ctx, :post, token(pending)).status == 303
      assert {:ok, %{status: :refunded}} = Workspace.view(ctx, :participant)
      assert {:ok, :closed} = HeldRight.observe(ctx.session, ctx.grant)
      assert [%{id: ^id, acknowledged_at: at}] = effects(ctx)
      refute is_nil(at)
    end

    defp effects(ctx) do
      SyntheticCorrection
      |> Ash.Query.filter(source_id == ^ctx.purchase_id)
      |> Ash.read!(authorize?: false)
    end

    defp token(response) do
      [_, token] = Regex.run(~r/name="token" value="([^"]+)"/, response.resp_body)
      token
    end

    # Each HTTP request owns a separate connection from the paid fixture.
    defp commerce(ctx, method, token \\ nil) do
      Task.async(fn ->
        origin = "http://127.0.0.1:4000"
        body = if token, do: URI.encode_query(%{"action" => "settle", "token" => token})

        Plug.Test.conn(method, origin <> "/", body)
        |> Plug.Conn.put_req_header("origin", origin)
        |> Local.call({ctx, :commerce, "fictional lab key"})
      end)
      |> Task.await(:infinity)
    end

    defp check_replacement(ctx, setup, expected, next_action) do
      actions = setup ++ ~w(reassess regenerate)

      for {action, version} <- Enum.with_index(actions) do
        assert {:ok, _} =
                 Workspace.command(ctx, :participant, version, %{
                   "action" => action,
                   "choice" => "a"
                 })
      end

      assert {:ok, %{status: ^expected, history_count: 2}} = Workspace.view(ctx, :participant)

      assert {:ok, _} =
               Workspace.command(ctx, :participant, length(actions), %{"action" => next_action})

      assert {:ok, %{status: :active}} = Workspace.view(ctx, :participant)
    end

    defp exercise(ctx) do
      if System.get_env("FP005_SERVE") == "1" or System.get_env("FP005_BROWSER") == "1" do
        FP005Lab.Local.run(ctx)
      else
        assert {:ok, %{status: :intake, version: 0}} = Workspace.view(ctx, :participant)

        for {role, action} <- [
              editor: "approve_en",
              reviewer: "publish",
              publisher: "save",
              participant: "settle"
            ] do
          assert {:error, :denied} =
                   Workspace.command(ctx, role, 0, %{
                     "action" => action,
                     "en" => "Title",
                     "af" => "Titel"
                   })
        end

        assert {:error, :denied} =
                 Workspace.command(ctx, :participant, 0, %{
                   "action" => "intake",
                   "choice" => "a",
                   "exclude" => "unknown"
                 })

        assert {:error, _} = Workspace.command(ctx, :participant, 0, %{"action" => "publish"})

        assert {:ok, _} =
                 Workspace.command(ctx, :participant, 0, %{"action" => "intake", "choice" => "a"})

        assert {:error, :stale} =
                 Workspace.command(ctx, :participant, 0, %{"action" => "generate"})

        assert {:ok, _} = Workspace.command(ctx, :participant, 1, %{"action" => "generate"})
        assert {:ok, %{status: :delivered, days: days}} = Workspace.view(ctx, :participant)
        assert length(days) == 7 and Enum.all?(days, &(length(&1.meals) == 3))
        assert {:ok, original_meals} = meal_identity(ctx)
        assert original_meals == expected_meals("recipe-a", "recipe-b")
        assert {:error, _} = Workspace.command(ctx, :participant, 2, %{"action" => "refund"})
        assert {:error, _} = Workspace.view(%{ctx | subject: Ecto.UUID.generate()}, :participant)

        for {action, v} <-
              Enum.with_index(~w(activate progress pause resume switch_locale switch_unit), 2) do
          assert {:ok, _} =
                   Workspace.command(ctx, :participant, v, %{
                     "action" => action,
                     "rating" => "good"
                   })
        end

        assert {:ok, %{status: :active, locale: :af, unit: :kcal, entries: 1}} =
                 Workspace.view(ctx, :participant)

        assert {:ok, ^original_meals} = meal_identity(ctx)
        assert {:error, _} = Workspace.command(ctx, :participant, 8, %{"action" => "regenerate"})
        assert {:ok, 9} = Workspace.command(ctx, :participant, 8, %{"action" => "reassess"})
        assert {:ok, 10} = Workspace.command(ctx, :participant, 9, %{"action" => "regenerate"})

        assert {:ok, %{history_count: 2, locale: :af, unit: :kcal}} =
                 Workspace.view(ctx, :participant)

        assert {:ok, replacement_meals} = meal_identity(ctx)
        assert replacement_meals == expected_meals("recipe-b", "recipe-a")
        assert {:error, _} = Workspace.command(ctx, :participant, 10, %{"action" => "regenerate"})
        assert {:ok, _} = Workspace.command(ctx, :publisher, 10, %{"action" => "withdraw"})
        assert {:ok, %{status: :withdrawn, days: []}} = Workspace.view(ctx, :participant)
        assert {:error, :denied} = Workspace.usage(ctx)

        assert {:error, _} =
                 Workspace.command(ctx, :participant, 11, %{
                   "action" => "progress",
                   "rating" => "hard"
                 })
      end
    end

    defp meal_identity(ctx) do
      WorkspaceStore.run(ctx, :read, fn state, _version ->
        {:ok,
         Enum.map(state.lifecycle.library.delivery.result, &{&1.slot, &1.option, &1.version})}
      end)
    end

    defp expected_meals(odd, even) do
      Enum.map(1..7, fn slot ->
        recipe = if rem(slot, 2) == 0, do: even, else: odd
        {slot, recipe, recipe <> "-1"}
      end)
    end
  end
end
