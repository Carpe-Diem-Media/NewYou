if System.get_env("FP005_WORKSPACE") == "1" do
  System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

  defmodule FP005Lab.WorkspaceTest do
    use ExUnit.Case, async: false
    alias FP005Lab.{Workspace, Demo}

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

          "purchases" ->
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

          "recovery" ->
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
      act.(:participant, checked, %{"action" => "resume"})

      assert {:ok, %{status: :active, title: "Corrected", days: days, history_count: 2}} =
               Workspace.view(ctx, :participant)

      assert length(days) == 7
      assert {:ok, rows} = NewYou.FP004Lab.Protocol.history(ctx.scope, ctx.owner)
      assert Enum.count(rows, &(&1.version == 2 and &1.fixture_case == :a)) == 3
      assert length(Enum.uniq_by(rows, & &1.review_operation)) == 7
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

        assert {:error, _} = Workspace.command(ctx, :participant, 8, %{"action" => "regenerate"})
        assert {:ok, 9} = Workspace.command(ctx, :participant, 8, %{"action" => "reassess"})
        assert {:ok, 10} = Workspace.command(ctx, :participant, 9, %{"action" => "regenerate"})
        assert {:ok, %{history_count: 2, days: new_days}} = Workspace.view(ctx, :participant)
        refute hd(new_days).meals == hd(days).meals
        assert {:error, _} = Workspace.command(ctx, :participant, 10, %{"action" => "regenerate"})
        assert {:ok, _} = Workspace.command(ctx, :publisher, 10, %{"action" => "withdraw"})
        assert {:ok, %{status: :withdrawn, days: []}} = Workspace.view(ctx, :participant)

        assert {:error, _} =
                 Workspace.command(ctx, :participant, 11, %{
                   "action" => "progress",
                   "rating" => "hard"
                 })
      end
    end
  end
end
