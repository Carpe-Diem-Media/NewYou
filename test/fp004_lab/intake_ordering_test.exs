if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.IntakeOrderingTest do
    use ExUnit.Case, async: false
    alias Ecto.Adapters.SQL.Sandbox
    alias NewYou.{FP004Lab, Repo}
    alias NewYou.FP004Lab.{Authority, OrderedRace}

    setup_all do
      FP004Lab.Fixture.migrate()
    end

    setup do
      :ok = Sandbox.checkout(Repo, sandbox: false)
      FP004Lab.Fixture.subject()
    end

    test "re-review preserves the original intake context and binds new answers to current authority",
         c do
      answer = input(:height, "negative")
      assert {:ok, first} = FP004Lab.save_intake(c.subject, c.credentials, answer)
      assert first.reviewed_generation == 1
      assert_context(first, c.credentials)

      current =
        Enum.reduce([:session, :right, :purpose], c.credentials, fn key, credentials ->
          assert {:ok, replacement} = FP004Lab.rotate(c.subject, c.owner, key)
          Map.put(credentials, key, replacement)
        end)

      assert :ok = FP004Lab.invalidate_review(c.subject, c.owner)
      assert {:error, :denied} = FP004Lab.save_intake(c.subject, current, answer)
      assert :ok = FP004Lab.review(c.subject, c.owner)
      assert {:error, :denied} = FP004Lab.save_intake(c.subject, c.credentials, answer)
      assert {:ok, ^first} = FP004Lab.save_intake(c.subject, current, answer)
      assert {:ok, second} = FP004Lab.save_intake(c.subject, current, input(:weight, "unknown"))
      assert second.reviewed_generation == 2
      assert_context(second, current)
      assert {:ok, [^first, ^second]} = FP004Lab.history(c.subject, current)
    end

    defp assert_context(event, credentials) do
      for {key, field} <- [session: :session_ref, right: :right_ref, purpose: :purpose_ref] do
        digest =
          :crypto.hash(:sha256, [
            event.subject_id,
            Atom.to_string(key),
            Map.fetch!(credentials, key)
          ])

        assert Map.fetch!(event, field) == Base.encode16(digest)
      end
    end

    test "rollback releases the operation and the first version", c do
      answer = input(:height, "negative")

      assert {:error, _} =
               Ash.transact(Authority, fn ->
                 assert {:ok, _} = FP004Lab.save_intake(c.subject, c.credentials, answer)
                 {:error, "forced synthetic rollback"}
               end)

      assert {:ok, []} = FP004Lab.history(c.subject, c.credentials)
      assert {:ok, %{version: 1}} = FP004Lab.save_intake(c.subject, c.credentials, answer)
    end

    for {first, second} <- [{"present", "negative"}, {"negative", "present"}] do
      test "opposite intake observations survive in order #{first}", c do
        base = %{
          operation_id: Ecto.UUID.generate(),
          field: :height,
          kind: :observation,
          effective_at: ~U[2026-01-01 00:00:00Z],
          value: unquote(first)
        }

        other = %{base | operation_id: Ecto.UUID.generate(), value: unquote(second)}
        save = fn input -> FP004Lab.save_intake(c.subject, c.credentials, input) end

        assert {:reply_lost, :reply_lost} =
                 OrderedRace.lose_replies(Authority, fn -> save.(base) end, fn -> save.(other) end)

        assert {:ok, history} = FP004Lab.history(c.subject, c.credentials)
        assert Enum.map(history, & &1.value) == [base.value, other.value]

        assert {:ok, %{status: :partial, fields: %{height: :conflict}}} =
                 FP004Lab.progress(c.subject, c.credentials, :standard)

        assert {:ok, replay} = save.(base)
        assert replay.id == hd(history).id
        [first, second] = history
        assert {:unresolved, ^history} = FP004Lab.Intake.resolve(history, :height)

        withdraw = input(:height, nil, %{kind: :retraction, parent_id: second.id})
        assert {:ok, _} = save.(withdraw)
        assert {:ok, resolved} = FP004Lab.history(c.subject, c.credentials)
        assert {:resolved, ^first} = FP004Lab.Intake.resolve(resolved, :height)

        assert {:error, :invalid_lineage} =
                 save.(%{
                   withdraw
                   | operation_id: Ecto.UUID.generate(),
                     kind: :correction,
                     value: second.value
                 })

        assert {:ok, ^resolved} = FP004Lab.history(c.subject, c.credentials)

        assert {:ok, %{fields: %{height: answer}}} =
                 FP004Lab.progress(c.subject, c.credentials, :standard)

        assert answer == first.value
      end
    end

    for first <- ["negative", "present"] do
      test "competing detail corrections use the same base, #{first} first", c do
        save = fn attrs -> FP004Lab.save_intake(c.subject, c.credentials, attrs) end
        assert {:ok, trigger} = save.(input(:conditional_trigger, "present"))

        assert {:ok, detail} =
                 save.(input(:conditional_detail, "unknown", %{activation_id: trigger.id}))

        edit = fn value ->
          input(:conditional_detail, value, %{
            activation_id: trigger.id,
            parent_id: detail.id,
            kind: :correction
          })
        end

        a = edit.(unquote(first))
        b = edit.(if a.value == "negative", do: "present", else: "negative")

        assert {:reply_lost, {:error, :invalid_lineage}} =
                 OrderedRace.lose_replies(Authority, fn -> save.(a) end, fn -> save.(b) end)

        assert {:ok, [_, _, winner] = history} = FP004Lab.history(c.subject, c.credentials)
        assert winner.parent_id == detail.id and winner.activation_id == trigger.id

        assert {:ok, %{fields: %{conditional_detail: value}} = progress} =
                 FP004Lab.progress(c.subject, c.credentials, :standard)

        assert value == a.value
        assert {:ok, replay} = save.(a)
        assert replay.id == winner.id
        assert {:error, :replay_mismatch} = save.(%{a | value: b.value})
        assert {:error, :invalid_lineage} = save.(b)
        assert {:ok, ^history} = FP004Lab.history(c.subject, c.credentials)
        assert {:ok, ^progress} = FP004Lab.progress(c.subject, c.credentials, :standard)
      end
    end

    test "a fresh BEAM recovers a committed detail after the writer loses its reply", c do
      assert {:ok, trigger} =
               FP004Lab.save_intake(
                 c.subject,
                 c.credentials,
                 input(:conditional_trigger, "present")
               )

      save = fn attrs -> FP004Lab.save_intake(c.subject, c.credentials, attrs) end

      assert {:ok, old} =
               save.(input(:conditional_detail, "present", %{activation_id: trigger.id}))

      assert {:ok, rival} = save.(input(:conditional_trigger, "negative"))

      assert {:ok, reopened} =
               save.(input(:conditional_trigger, nil, %{kind: :retraction, parent_id: rival.id}))

      detail = input(:conditional_detail, "negative", %{activation_id: reopened.id})

      {pid, ref} =
        spawn_monitor(fn ->
          Sandbox.unboxed_run(Repo, fn ->
            {:ok, _} = FP004Lab.save_intake(c.subject, c.credentials, detail)
            exit(:reply_lost)
          end)
        end)

      assert_receive {:DOWN, ^ref, :process, ^pid, :reply_lost}, 5_000

      assert {:ok, [^trigger, ^old, ^rival, ^reopened, committed] = history} =
               FP004Lab.history(c.subject, c.credentials)

      port =
        Port.open({:spawn_executable, System.find_executable("mise")}, [
          :binary,
          :exit_status,
          :stderr_to_stdout,
          args: [
            "exec",
            "--",
            "mix",
            "run",
            "--no-compile",
            "-e",
            "NewYou.FP004Lab.Restart.intake()"
          ],
          env: [{~c"ERL_FLAGS", ~c"+S 2:2"}]
        ])

      payload = %{
        subject: c.subject,
        credentials: c.credentials,
        input: detail,
        id: committed.id,
        session_ref: committed.session_ref,
        recorded_at: committed.recorded_at
      }

      true = Port.command(port, Jason.encode!(payload) <> "\n")
      assert_receive {^port, {:exit_status, 0}}, 30_000
      assert {:ok, ^history} = FP004Lab.history(c.subject, c.credentials)
    end

    for order <- [:deactivate, :detail] do
      test "activation serializes with detail when #{order} commits first", c do
        save = fn attrs -> FP004Lab.save_intake(c.subject, c.credentials, attrs) end
        assert {:ok, trigger} = save.(input(:conditional_trigger, "present"))
        detail = input(:conditional_detail, "negative", %{activation_id: trigger.id})

        close = fn ->
          save.(
            input(:conditional_trigger, "negative", %{kind: :correction, parent_id: trigger.id})
          )
        end

        submit = fn -> save.(detail) end

        case unquote(order) do
          :deactivate ->
            assert {{:ok, _}, {:error, :invalid_lineage}} =
                     OrderedRace.run(Authority, close, submit)

            assert {:ok, [_, %{version: 2}]} = FP004Lab.history(c.subject, c.credentials)

          :detail ->
            assert {{:ok, child}, {:ok, _}} = OrderedRace.run(Authority, submit, close)
            assert {:ok, replay} = submit.()
            assert replay.id == child.id
            assert {:ok, [_, _, %{version: 3}]} = FP004Lab.history(c.subject, c.credentials)
        end

        assert {:ok, %{activation_id: nil, fields: %{conditional_detail: :inactive}}} =
                 FP004Lab.progress(c.subject, c.credentials, :standard)
      end
    end

    for order <- [:withdraw, :correct] do
      test "trigger withdrawal races a historical detail correction, #{order} first", c do
        save = fn attrs -> FP004Lab.save_intake(c.subject, c.credentials, attrs) end
        assert {:ok, trigger} = save.(input(:conditional_trigger, "present"))

        assert {:ok, detail} =
                 save.(input(:conditional_detail, "unknown", %{activation_id: trigger.id}))

        edit =
          input(:conditional_detail, "present", %{
            activation_id: trigger.id,
            parent_id: detail.id,
            kind: :correction
          })

        withdrawal = input(:conditional_trigger, nil, %{parent_id: trigger.id, kind: :retraction})
        close = fn -> save.(withdrawal) end
        correct = fn -> save.(edit) end

        case unquote(order) do
          :withdraw ->
            assert {{:ok, closed}, {:error, :invalid_lineage}} =
                     OrderedRace.run(Authority, close, correct)

            assert {:ok, [^trigger, ^detail, ^closed] = history} =
                     FP004Lab.history(c.subject, c.credentials)

            assert {:error, :invalid_lineage} = correct.()
            assert {:ok, ^history} = FP004Lab.history(c.subject, c.credentials)

          :correct ->
            assert {{:ok, changed}, {:ok, closed}} = OrderedRace.run(Authority, correct, close)
            assert {:ok, ^changed} = correct.()

            assert {:ok, [^trigger, ^detail, ^changed, ^closed]} =
                     FP004Lab.history(c.subject, c.credentials)
        end

        assert {:ok, %{activation_id: nil, fields: %{conditional_detail: :inactive}}} =
                 FP004Lab.progress(c.subject, c.credentials, :standard)
      end
    end

    test "committed conditional withdrawal invalidates progress and preserves its exact scope",
         c do
      save = fn attrs -> FP004Lab.save_intake(c.subject, c.credentials, attrs) end
      progress = fn -> FP004Lab.progress(c.subject, c.credentials, :standard) end

      for field <- FP004Lab.Intake.required(:standard) do
        assert {:ok, _} = save.(input(field, "negative"))
      end

      assert {:ok, trigger} = save.(input(:conditional_trigger, "present"))

      assert {:ok, detail} =
               save.(input(:conditional_detail, "negative", %{activation_id: trigger.id}))

      assert {:ok, %{status: :complete}} = progress.()
      assert {:ok, before} = FP004Lab.history(c.subject, c.credentials)

      request =
        input(:conditional_detail, nil, %{
          activation_id: trigger.id,
          parent_id: detail.id,
          kind: :retraction
        })

      assert {:ok, retired} = save.(request)

      assert {retired.subject_id, retired.field, retired.parent_id, retired.activation_id,
              retired.value} ==
               {c.subject, :conditional_detail, detail.id, trigger.id, nil}

      assert {:ok, ^retired} = save.(Map.delete(request, :value))

      for mismatch <- [
            %{request | activation_id: detail.id},
            %{request | parent_id: trigger.id},
            %{request | field: :height}
          ] do
        assert {:error, :replay_mismatch} = save.(mismatch)
      end

      assert {:ok,
              %{
                status: :partial,
                unresolved: [:conditional_detail],
                fields: %{conditional_detail: :missing}
              }} = progress.()

      assert {:ok, history} = FP004Lab.history(c.subject, c.credentials)
      assert history == before ++ [retired]
    end

    for first_field <- [:preference, :allergy] do
      test "the same synthetic food retains both meanings when #{first_field} changes first", c do
        input = fn field, value ->
          Map.merge(c.input, %{field: field, value: value, operation_id: Ecto.UUID.generate()})
        end

        save = fn answer -> FP004Lab.save_intake(c.subject, c.credentials, answer) end

        for field <- [:intolerance, :dislike, :ethical_exclusion, :religious_exclusion] do
          assert {:ok, _} = save.(input.(field, "negative"))
        end

        assert {:ok, pref} = save.(input.(:preference, "present"))
        assert {:ok, allergy} = save.(input.(:allergy, "negative"))

        change = fn field, parent, value ->
          fn ->
            save.(Map.merge(input.(field, value), %{kind: :correction, parent_id: parent.id}))
          end
        end

        pref_edit = change.(:preference, pref, "negative")
        medical_edit = change.(:allergy, allergy, "present")

        {first, second} =
          if unquote(first_field) == :preference,
            do: {pref_edit, medical_edit},
            else: {medical_edit, pref_edit}

        assert {{:ok, _}, {:ok, _}} = OrderedRace.run(Authority, first, second)
        assert {:ok, history} = FP004Lab.history(c.subject, c.credentials)

        assert [%{value: "present", parent_id: parent}] =
                 FP004Lab.Intake.current(history, :allergy)

        assert parent == allergy.id

        assert [%{value: "negative", parent_id: parent}] =
                 FP004Lab.Intake.current(history, :preference)

        assert parent == pref.id
        assert length(history) == 8
      end
    end

    test "suppression serializes with intake saves in either order", c do
      save = fn ->
        FP004Lab.save_intake(c.subject, c.credentials, %{
          operation_id: Ecto.UUID.generate(),
          field: :height,
          kind: :observation,
          effective_at: ~U[2026-01-01 00:00:00Z],
          value: "negative"
        })
      end

      assert {:ok, {:error, _}} =
               OrderedRace.run(Authority, fn -> FP004Lab.suppress(c.subject, c.owner) end, save)

      assert {:error, _} = FP004Lab.progress(c.subject, c.credentials, :standard)
      other = FP004Lab.Fixture.subject()

      write = fn ->
        FP004Lab.save_intake(other.subject, other.credentials, %{
          operation_id: Ecto.UUID.generate(),
          field: :height,
          kind: :observation,
          effective_at: ~U[2026-01-01 00:00:00Z],
          value: "negative"
        })
      end

      assert {{:ok, _}, :ok} =
               OrderedRace.run(Authority, write, fn ->
                 FP004Lab.suppress(other.subject, other.owner)
               end)

      assert {:error, _} = FP004Lab.history(other.subject, other.credentials)
    end

    test "conditional requirement is re-evaluated on resume and correction", c do
      %{rows: [[reader]]} = Repo.query!("SELECT pg_backend_pid()")

      writer =
        Task.async(fn ->
          Sandbox.unboxed_run(Repo, fn ->
            %{rows: [[writer]]} = Repo.query!("SELECT pg_backend_pid()")

            assert {:error, _} =
                     FP004Lab.save_intake(
                       c.subject,
                       c.credentials,
                       input(:conditional_detail, "present")
                     )

            for field <- FP004Lab.Intake.required(:standard) do
              assert {:ok, _} =
                       FP004Lab.save_intake(c.subject, c.credentials, input(field, "negative"))
            end

            assert {:ok, trigger} =
                     FP004Lab.save_intake(
                       c.subject,
                       c.credentials,
                       input(:conditional_trigger, "present")
                     )

            assert {:ok, %{status: :partial}} =
                     FP004Lab.progress(c.subject, c.credentials, :standard)

            assert {:ok, _} =
                     FP004Lab.save_intake(
                       c.subject,
                       c.credentials,
                       input(:conditional_detail, "negative", %{activation_id: trigger.id})
                     )

            assert {:ok, %{status: :complete}} =
                     FP004Lab.progress(c.subject, c.credentials, :standard)

            assert {:ok, off} =
                     FP004Lab.save_intake(
                       c.subject,
                       c.credentials,
                       input(:conditional_trigger, "negative", %{
                         kind: :correction,
                         parent_id: trigger.id
                       })
                     )

            assert {:ok, %{status: :complete}} =
                     FP004Lab.progress(c.subject, c.credentials, :standard)

            assert {:ok, _} =
                     FP004Lab.save_intake(
                       c.subject,
                       c.credentials,
                       input(:conditional_trigger, "present", %{
                         kind: :correction,
                         parent_id: off.id
                       })
                     )

            assert {:ok, %{status: :partial}} =
                     FP004Lab.progress(c.subject, c.credentials, :standard)

            {writer, trigger.id}
          end)
        end)

      {backend, old} = Task.await(writer)
      refute backend == reader

      assert {:ok, %{activation_id: active} = before_progress} =
               FP004Lab.progress(c.subject, c.credentials, :standard)

      assert {:ok, before_history} = FP004Lab.history(c.subject, c.credentials)
      previous = Enum.find(before_history, &(&1.field == :conditional_detail))

      for detail <- [
            input(:conditional_detail, "present", %{activation_id: old}),
            input(:conditional_detail, "present", %{
              activation_id: active,
              parent_id: previous.id,
              kind: :correction
            }),
            input(:conditional_detail, "present")
          ] do
        assert {:error, :invalid_lineage} = FP004Lab.save_intake(c.subject, c.credentials, detail)
        assert {:ok, ^before_history} = FP004Lab.history(c.subject, c.credentials)
        assert {:ok, ^before_progress} = FP004Lab.progress(c.subject, c.credentials, :standard)
      end

      assert {:ok, %{status: :partial}} = FP004Lab.progress(c.subject, c.credentials, :standard)

      assert {:ok, _} =
               FP004Lab.save_intake(
                 c.subject,
                 c.credentials,
                 input(:conditional_detail, "present", %{activation_id: active})
               )

      assert {:ok, %{status: :complete}} = FP004Lab.progress(c.subject, c.credentials, :standard)
      assert {:ok, history} = FP004Lab.history(c.subject, c.credentials)

      assert Enum.map(Enum.filter(history, &(&1.field == :conditional_detail)), & &1.value) == [
               "negative",
               "present"
             ]

      assert {:ok, _} =
               FP004Lab.save_intake(
                 c.subject,
                 c.credentials,
                 input(:conditional_detail, "negative", %{activation_id: active})
               )

      assert {:ok, %{status: :partial}} = FP004Lab.progress(c.subject, c.credentials, :standard)
    end

    test "the synthetic catalogue preserves each permitted answer through progress and history",
         c do
      required =
        ~w(birth_date_marker height weight outcome weight_change pregnancy breastfeeding allergy intolerance condition medication screening symptoms activity meals frequency hunger energy sleep)a

      optional = ~w(ethical_exclusion religious_exclusion dislike preference supplement)a
      fields = [:conditional_trigger, :conditional_detail | required ++ optional]
      assert Enum.sort(FP004Lab.Intake.fields()) == Enum.sort(fields)
      assert {:ok, empty} = FP004Lab.progress(c.subject, c.credentials, :standard)
      assert empty.required == required
      assert empty.status == :partial
      assert empty.fields.conditional_detail == :inactive

      for field <- [:conditional_trigger | required ++ optional],
          do: assert(empty.fields[field] == :missing)

      events = Enum.flat_map(fields, &catalogue_answers(c, &1))

      assert {:ok, %{fields: answers, status: :complete, version: version}} =
               FP004Lab.progress(c.subject, c.credentials, :standard)

      assert version == length(events)
      for field <- fields, do: assert(answers[field] == "present")
      assert {:ok, history} = FP004Lab.history(c.subject, c.credentials)
      assert Enum.map(history, & &1.id) == Enum.map(events, & &1.id)
    end

    defp catalogue_answers(c, field) do
      assert {:ok, before} = FP004Lab.progress(c.subject, c.credentials, :standard)

      scope =
        if field == :conditional_detail, do: %{activation_id: before.activation_id}, else: %{}

      withheld =
        if field in [:allergy, :intolerance, :supplement], do: ["prefer_not_to_answer"], else: []

      not_tested = if field == :supplement, do: ["not_tested"], else: []
      values = ["negative", "unknown"] ++ withheld ++ not_tested ++ ["present"]

      {events, _} =
        Enum.map_reduce(values, nil, fn value, parent ->
          binding =
            if parent,
              do: Map.merge(scope, %{parent_id: parent.id, kind: :correction}),
              else: scope

          assert {:ok, event} =
                   FP004Lab.save_intake(c.subject, c.credentials, input(field, value, binding))

          assert {:ok, progress} = FP004Lab.progress(c.subject, c.credentials, :standard)
          assert Map.fetch!(progress.fields, field) == value
          {event, event}
        end)

      events
    end

    defp input(field, value, overrides \\ %{}) do
      Map.merge(
        %{
          operation_id: Ecto.UUID.generate(),
          field: field,
          value: value,
          kind: :observation,
          effective_at: ~U[2026-01-01 00:00:00Z]
        },
        overrides
      )
    end
  end
end
