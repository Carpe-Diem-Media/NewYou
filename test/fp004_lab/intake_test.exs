if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.IntakeTest do
    use ExUnit.Case, async: false
    alias Ecto.Adapters.SQL.Sandbox
    alias NewYou.{FP004Lab, Repo}

    setup_all do
      FP004Lab.Fixture.migrate()
    end

    setup do
      :ok = Sandbox.checkout(Repo)
      FP004Lab.Fixture.subject()
    end

    defp input(field, value, extra \\ %{}) do
      Map.merge(
        %{
          operation_id: Ecto.UUID.generate(),
          field: field,
          value: value,
          kind: :observation,
          effective_at: ~U[2026-01-01 00:00:00Z]
        },
        extra
      )
    end

    test "one operation namespace preserves the original authority and field on replay", c do
      save = fn attrs -> FP004Lab.save_intake(c.subject, c.credentials, attrs) end
      assert {:ok, generic} = FP004Lab.write(c.subject, c.credentials, c.input)
      answer = input(:height, "negative")
      assert {:error, :replay_mismatch} = save.(%{answer | operation_id: generic.operation_id})
      assert {:ok, first} = save.(answer)
      assert {:error, :replay_mismatch} = save.(%{answer | field: :weight})

      assert {:error, :denied} =
               FP004Lab.write(c.subject, c.credentials, %{
                 c.input
                 | operation_id: first.operation_id
               })

      assert first.version == 2
      assert first.reviewed_generation == 1
      assert %DateTime{} = first.recorded_at

      assert Map.take(first, [:session_ref, :right_ref, :purpose_ref]) ==
               Map.take(generic, [:session_ref, :right_ref, :purpose_ref])

      assert {:ok, session} = FP004Lab.rotate(c.subject, c.owner, :session)
      credentials = %{c.credentials | session: session}
      assert :ok = FP004Lab.invalidate_review(c.subject, c.owner)
      assert {:error, :denied} = FP004Lab.save_intake(c.subject, credentials, answer)
      assert :ok = FP004Lab.review(c.subject, c.owner)
      assert {:ok, ^first} = FP004Lab.save_intake(c.subject, credentials, answer)
      assert {:ok, next} = FP004Lab.save_intake(c.subject, credentials, input(:weight, "unknown"))
      assert next.reviewed_generation == 2 and next.version == 3
      refute next.session_ref == first.session_ref
      assert next.right_ref == first.right_ref and next.purpose_ref == first.purpose_ref
      assert {:ok, [^generic, ^first, ^next]} = FP004Lab.history(c.subject, credentials)
    end

    test "value-free withdrawals cannot replay across generic and structured fields", c do
      save = fn attrs -> FP004Lab.save_intake(c.subject, c.credentials, attrs) end
      assert {:ok, first} = save.(input(:weight, "present"))
      withdrawal = input(:weight, nil, %{kind: :retraction, parent_id: first.id})
      assert {:error, :invalid_payload} = save.(%{withdrawal | value: "negative"})
      assert {:ok, event} = save.(Map.delete(withdrawal, :value))
      assert {:ok, ^event} = save.(withdrawal)
      assert {:error, :replay_mismatch} = save.(%{withdrawal | field: :height})

      assert {:error, :denied} =
               FP004Lab.write(c.subject, c.credentials, Map.delete(withdrawal, :field))

      assert {:ok, original} = FP004Lab.write(c.subject, c.credentials, c.input)
      other = %{withdrawal | operation_id: Ecto.UUID.generate(), parent_id: original.id}
      assert {:ok, retired} = FP004Lab.write(c.subject, c.credentials, Map.delete(other, :field))
      assert {:error, :replay_mismatch} = save.(other)

      assert {:ok, [^first, ^event, ^original, ^retired]} =
               FP004Lab.history(c.subject, c.credentials)
    end

    test "withdrawal of a competing trigger reopens participation without reviving prior detail",
         c do
      save = fn attrs -> FP004Lab.save_intake(c.subject, c.credentials, attrs) end
      progress = fn -> FP004Lab.progress(c.subject, c.credentials, :standard) end
      assert {:ok, original} = save.(input(:conditional_trigger, "present"))
      stale = input(:conditional_detail, "present", %{activation_id: original.id})
      assert {:ok, old} = save.(stale)
      assert {:ok, competing} = save.(input(:conditional_trigger, "negative"))

      assert {:ok,
              %{
                activation_id: nil,
                fields: %{conditional_trigger: :conflict, conditional_detail: :inactive}
              }} = progress.()

      assert {:ok, reopened} =
               save.(
                 input(:conditional_trigger, nil, %{kind: :retraction, parent_id: competing.id})
               )

      assert {:ok,
              %{
                activation_id: epoch,
                fields: %{conditional_trigger: "present", conditional_detail: :missing}
              } = partial} = progress.()

      assert epoch == reopened.id and :conditional_detail in partial.unresolved
      assert {:ok, ^old} = save.(stale)
      assert {:ok, before} = FP004Lab.history(c.subject, c.credentials)

      for attrs <- [
            %{stale | operation_id: Ecto.UUID.generate()},
            input(:conditional_detail, "negative", %{
              kind: :correction,
              parent_id: old.id,
              activation_id: original.id
            }),
            input(:conditional_detail, nil, %{
              kind: :retraction,
              parent_id: old.id,
              activation_id: epoch
            })
          ] do
        assert {:error, :invalid_lineage} = save.(attrs)
        assert {:ok, ^before} = FP004Lab.history(c.subject, c.credentials)
        assert {:ok, ^partial} = progress.()
      end

      assert {:ok, fresh} = save.(input(:conditional_detail, "negative", %{activation_id: epoch}))

      assert {:ok, repeated} =
               save.(
                 input(:conditional_trigger, "present", %{
                   kind: :correction,
                   parent_id: original.id
                 })
               )

      assert {:ok, %{activation_id: new_id, fields: %{conditional_detail: :missing}}} =
               progress.()

      assert new_id == repeated.id

      assert {:error, :invalid_lineage} =
               save.(
                 input(:conditional_detail, "present", %{
                   kind: :correction,
                   parent_id: fresh.id,
                   activation_id: new_id
                 })
               )

      assert {:ok, _} =
               save.(
                 input(:conditional_trigger, nil, %{kind: :retraction, parent_id: repeated.id})
               )

      assert {:ok, %{activation_id: nil, fields: %{conditional_detail: :inactive}}} = progress.()
    end

    test "participation distinguishes omission, negative, uncertainty, withholding and rejection",
         c do
      save = fn attrs -> FP004Lab.save_intake(c.subject, c.credentials, attrs) end

      for {field, value} <- [
            height: "unknown",
            weight: "negative",
            allergy: "prefer_not_to_answer",
            supplement: "not_tested",
            conditional_trigger: "unknown"
          ] do
        assert {:ok, _} = save.(input(field, value))
      end

      assert {:error, :invalid_payload} = save.(input(:sleep, "prefer_not_to_answer"))

      assert {:ok,
              %{
                version: 5,
                fields: %{
                  sleep: :missing,
                  preference: :missing,
                  height: "unknown",
                  weight: "negative",
                  allergy: "prefer_not_to_answer",
                  supplement: "not_tested",
                  conditional_trigger: "unknown",
                  conditional_detail: :inactive
                }
              } = status} = FP004Lab.progress(c.subject, c.credentials, :standard)

      for field <- [:height, :sleep, :allergy, :conditional_trigger],
          do: assert(field in status.unresolved)

      for field <- [:weight, :supplement, :preference, :conditional_detail],
          do: refute(field in status.unresolved)

      assert {:ok, events} = FP004Lab.history(c.subject, c.credentials)
      refute Enum.any?(events, &(&1.field == :sleep))
    end

    test "database rejects a parent from another field and an invalid activation", c do
      save = fn attrs -> FP004Lab.save_intake(c.subject, c.credentials, attrs) end
      assert {:ok, trigger} = save.(input(:conditional_trigger, "present"))

      assert {:ok, detail} =
               save.(input(:conditional_detail, "present", %{activation_id: trigger.id}))

      assert {:ok, height} = save.(input(:height, "negative"))

      assert {:ok, edited} =
               save.(input(:height, "present", %{kind: :correction, parent_id: height.id}))

      other = FP004Lab.Fixture.subject()

      assert {:ok, foreign} =
               FP004Lab.save_intake(
                 other.subject,
                 other.credentials,
                 input(:conditional_trigger, "present")
               )

      assert {:ok, next} =
               save.(
                 input(:conditional_trigger, "present", %{
                   kind: :correction,
                   parent_id: trigger.id
                 })
               )

      assert {:ok, current} =
               save.(input(:conditional_detail, "negative", %{activation_id: next.id}))

      assert {:ok, child} =
               save.(
                 input(:conditional_detail, "present", %{
                   kind: :correction,
                   activation_id: next.id,
                   parent_id: current.id
                 })
               )

      assert {:ok, history} = FP004Lab.history(c.subject, c.credentials)

      for {column, event, target, constraint} <- [
            {"parent_id", edited, detail, "fp004_lab_parent_subject"},
            {"parent_id", child, detail, "fp004_lab_parent_subject"},
            {"activation_id", detail, height, "fp004_lab_activation_trigger"},
            {"activation_id", detail, foreign, "fp004_lab_activation_trigger"}
          ] do
        error =
          assert_raise Postgrex.Error, fn ->
            Repo.query!(
              "UPDATE fp004_lab_events SET #{column} = $1 WHERE id = $2",
              [Ecto.UUID.dump!(target.id), Ecto.UUID.dump!(event.id)],
              mode: :savepoint
            )
          end

        assert error.postgres.code == :foreign_key_violation
        assert error.postgres.constraint == constraint
      end

      assert {:ok, ^history} = FP004Lab.history(c.subject, c.credentials)
    end

    test "withdrawal is value-free, subject-bound and distinct from a generic replay", c do
      other = FP004Lab.Fixture.subject()
      save = fn attrs -> FP004Lab.save_intake(c.subject, c.credentials, attrs) end
      answer = input(:height, "present")
      assert {:ok, first} = save.(answer)
      assert {:ok, foreign} = FP004Lab.save_intake(other.subject, other.credentials, answer)
      assert first.id != foreign.id
      assert {:ok, ^foreign} = FP004Lab.save_intake(other.subject, other.credentials, answer)
      withdrawal = input(:height, nil, %{kind: :retraction, parent_id: first.id})

      for invalid <- [
            %{withdrawal | value: "negative"},
            %{withdrawal | field: :weight},
            %{withdrawal | parent_id: foreign.id},
            Map.delete(withdrawal, :parent_id),
            %{withdrawal | kind: :correction},
            input(:height, nil)
          ] do
        assert {:error, _} = save.(invalid)
      end

      assert {:ok, withdrawn} = save.(Map.delete(withdrawal, :value))
      assert is_nil(withdrawn.value) and withdrawn.parent_id == first.id

      for {event, value} <- [{first, nil}, {withdrawn, "negative"}] do
        error =
          assert_raise Postgrex.Error, fn ->
            Repo.query!(
              "UPDATE fp004_lab_events SET value = $1 WHERE id = $2",
              [value, Ecto.UUID.dump!(event.id)],
              mode: :savepoint
            )
          end

        assert error.postgres.constraint == "fp004_lab_kind"
      end

      assert {:ok, ^withdrawn} = save.(withdrawal)
      assert {:error, _} = save.(%{withdrawal | value: "present"})

      assert {:error, _} =
               FP004Lab.write(c.subject, c.credentials, Map.delete(withdrawal, :field))

      assert {:ok, [^first, ^withdrawn]} = FP004Lab.history(c.subject, c.credentials)
      assert {:ok, [^foreign]} = FP004Lab.history(other.subject, other.credentials)
    end

    test "conditional detail cannot reference another subject's activation", c do
      other = FP004Lab.Fixture.subject()
      trigger = input(:conditional_trigger, "present")
      assert {:ok, own} = FP004Lab.save_intake(c.subject, c.credentials, trigger)
      assert {:ok, foreign} = FP004Lab.save_intake(other.subject, other.credentials, trigger)
      detail = input(:conditional_detail, "negative", %{activation_id: foreign.id})
      assert {:error, :invalid_lineage} = FP004Lab.save_intake(c.subject, c.credentials, detail)

      assert {:ok, saved} =
               FP004Lab.save_intake(c.subject, c.credentials, %{detail | activation_id: own.id})

      error =
        assert_raise Postgrex.Error, fn ->
          Repo.query!(
            "UPDATE fp004_lab_events SET activation_id = $1 WHERE id = $2",
            [Ecto.UUID.dump!(foreign.id), Ecto.UUID.dump!(saved.id)],
            mode: :savepoint
          )
        end

      assert error.postgres.constraint == "fp004_lab_activation_trigger"
      assert {:ok, [^own, ^saved]} = FP004Lab.history(c.subject, c.credentials)
    end

    test "retirement denies intake and progress reconstruction", c do
      assert {:ok, review} = FP004Lab.review_empty(c.subject, c.owner)
      assert :ok = FP004Lab.apply_empty(c.subject, c.owner, review)

      assert {:error, :denied} =
               FP004Lab.save_intake(c.subject, c.credentials, input(:height, "negative"))

      assert {:error, :denied} = FP004Lab.progress(c.subject, c.credentials, :standard)
    end

    test "invalid input and stale replacements leave history and participation intact", c do
      save = fn attrs -> FP004Lab.save_intake(c.subject, c.credentials, attrs) end
      assert {:ok, first} = save.(input(:height, "negative"))
      edit = input(:height, "present", %{kind: :correction, parent_id: first.id})
      assert {:ok, current} = save.(edit)
      assert {:ok, history} = FP004Lab.history(c.subject, c.credentials)

      assert {:ok,
              %{catalogue: :standard, version: 2, fields: %{height: "present", weight: :missing}} =
                progress} = FP004Lab.progress(c.subject, c.credentials, :standard)

      for attrs <- [
            input(:invalid, "negative"),
            input(:height, "not_tested"),
            input(:height, "present", %{extra: true}),
            input(:height, "present", %{activation_id: first.id}),
            %{edit | value: "negative"},
            %{edit | operation_id: Ecto.UUID.generate()},
            %{edit | operation_id: Ecto.UUID.generate(), parent_id: 5}
          ] do
        assert {:error, _} = save.(attrs)
        assert {:ok, ^history} = FP004Lab.history(c.subject, c.credentials)
        assert {:ok, ^progress} = FP004Lab.progress(c.subject, c.credentials, :standard)
      end

      assert {:error, :invalid_catalogue} = FP004Lab.progress(c.subject, c.credentials, :bogus)

      assert {:ok, _} =
               save.(input(:height, nil, %{kind: :retraction, parent_id: current.id}))

      assert {:ok, %{fields: %{height: :missing}}} =
               FP004Lab.progress(c.subject, c.credentials, :standard)
    end

    test "database catalogue rejects forged combinations while generic records remain valid", c do
      assert {:ok, _} = FP004Lab.write(c.subject, c.credentials, c.input)

      for {field, value} <- [
            {"forged", "negative"},
            {"height", "not_tested"},
            {"weight", "prefer_not_to_answer"}
          ] do
        error =
          assert_raise Postgrex.Error, fn ->
            Repo.query!(
              "UPDATE fp004_lab_events SET field = $1, value = $2 WHERE subject_id = $3",
              [field, value, Ecto.UUID.dump!(c.subject)],
              mode: :savepoint
            )
          end

        assert error.postgres.constraint == "fp004_lab_source"
      end

      assert {:ok, [%{field: nil, value: "synthetic-a"}]} =
               FP004Lab.history(c.subject, c.credentials)
    end

    test "nineteen synthetic dispositions include an opaque birth-date marker, never a date", c do
      required =
        ~w(birth_date_marker height weight outcome weight_change pregnancy breastfeeding allergy intolerance condition medication screening symptoms activity meals frequency hunger energy sleep)a

      assert MapSet.new(FP004Lab.Intake.required(:standard)) == MapSet.new(required)

      assert {:error, _} =
               FP004Lab.save_intake(
                 c.subject,
                 c.credentials,
                 input(:birth_date_marker, "invalid-date")
               )

      for field <- required do
        value = if field == :allergy, do: "prefer_not_to_answer", else: "present"
        assert {:ok, _} = FP004Lab.save_intake(c.subject, c.credentials, input(field, value))
      end

      assert {:ok, %{status: :partial}} = FP004Lab.progress(c.subject, c.credentials, :standard)
      assert {:ok, history} = FP004Lab.history(c.subject, c.credentials)
      assert length(history) == 19
      assert [%{value: "prefer_not_to_answer"}] = FP004Lab.Intake.current(history, :allergy)
    end

    test "uncertain medication and separate supplement cannot imply dosage or replace each other",
         c do
      assert {:ok, med} =
               FP004Lab.save_intake(c.subject, c.credentials, input(:medication, "unknown"))

      assert {:ok, supplement} =
               FP004Lab.save_intake(c.subject, c.credentials, input(:supplement, "not_tested"))

      assert {:error, _} =
               FP004Lab.save_intake(
                 c.subject,
                 c.credentials,
                 input(:medication, "negative", %{kind: :correction, parent_id: supplement.id})
               )

      assert {:error, _} =
               FP004Lab.save_intake(
                 c.subject,
                 c.credentials,
                 input(:medication, "negative", %{dose: "synthetic"})
               )

      assert {:ok, [original, other]} = FP004Lab.history(c.subject, c.credentials)
      assert {original.id, original.value} == {med.id, "unknown"}
      assert {other.id, other.value} == {supplement.id, "not_tested"}
    end

    test "closed catalogue, progress, replay and changed requirements", c do
      assert {:ok, %{status: :partial}} = FP004Lab.progress(c.subject, c.credentials, :standard)

      for field <- FP004Lab.Intake.required(:standard) do
        assert {:ok, _} = FP004Lab.save_intake(c.subject, c.credentials, input(field, "negative"))
      end

      assert {:ok, %{status: :complete}} = FP004Lab.progress(c.subject, c.credentials, :standard)

      for field <- FP004Lab.Intake.required(:standard) do
        assert {:ok, history} = FP004Lab.history(c.subject, c.credentials)
        assert Enum.any?(history, &(&1.field == field and &1.value == "negative"))
      end

      assert {:ok, duplicate} =
               FP004Lab.save_intake(c.subject, c.credentials, input(:height, "negative"))

      assert {:ok, %{status: :partial, fields: %{height: :conflict}}} =
               FP004Lab.progress(c.subject, c.credentials, :standard)

      assert {:ok, _} =
               FP004Lab.save_intake(
                 c.subject,
                 c.credentials,
                 input(:height, nil, %{kind: :retraction, parent_id: duplicate.id})
               )

      assert {:ok, %{status: :complete}} = FP004Lab.progress(c.subject, c.credentials, :standard)
      assert {:ok, %{status: :partial}} = FP004Lab.progress(c.subject, c.credentials, :expanded)

      assert {:error, _} =
               FP004Lab.save_intake(c.subject, c.credentials, input(:unknown_field, "negative"))

      assert {:error, _} =
               FP004Lab.save_intake(
                 c.subject,
                 c.credentials,
                 input(:height, "prefer_not_to_answer")
               )

      assert {:error, _} =
               FP004Lab.save_intake(
                 c.subject,
                 Map.put(c.credentials, :purpose, Ecto.UUID.generate()),
                 input(:height, "negative")
               )

      a = input(:supplement, "unknown")
      assert {:ok, first} = FP004Lab.save_intake(c.subject, c.credentials, a)
      assert {:ok, replay} = FP004Lab.save_intake(c.subject, c.credentials, a)
      assert first.id == replay.id

      assert {:error, _} =
               FP004Lab.save_intake(c.subject, c.credentials, %{a | value: "negative"})

      assert {:ok, _} = FP004Lab.save_intake(c.subject, c.credentials, input(:height, "unknown"))
      assert {:ok, %{status: :partial}} = FP004Lab.progress(c.subject, c.credentials, :standard)
      assert :ok = FP004Lab.suppress(c.subject, c.owner)
      assert {:error, _} = FP004Lab.progress(c.subject, c.credentials, :standard)
      assert {:error, _} = FP004Lab.save_intake(c.subject, c.credentials, a)
    end

    test "conditional fields, correction and generic write cannot bypass catalogue", c do
      detail = input(:conditional_detail, "negative")
      assert {:error, _} = FP004Lab.save_intake(c.subject, c.credentials, detail)

      assert {:ok, trigger} =
               FP004Lab.save_intake(
                 c.subject,
                 c.credentials,
                 input(:conditional_trigger, "present")
               )

      assert {:ok, %{status: :partial}} = FP004Lab.progress(c.subject, c.credentials, :standard)
      detail = Map.put(detail, :activation_id, trigger.id)
      assert {:ok, detail_event} = FP004Lab.save_intake(c.subject, c.credentials, detail)

      assert {:ok, _} =
               FP004Lab.save_intake(
                 c.subject,
                 c.credentials,
                 input(:conditional_trigger, "negative", %{
                   kind: :correction,
                   parent_id: trigger.id
                 })
               )

      assert {:error, _} =
               FP004Lab.save_intake(
                 c.subject,
                 c.credentials,
                 input(:conditional_detail, "unknown")
               )

      assert {:error, _} =
               FP004Lab.write(
                 c.subject,
                 c.credentials,
                 %{c.input | kind: :correction} |> Map.put(:parent_id, detail_event.id)
               )

      assert {:ok, history} = FP004Lab.history(c.subject, c.credentials)
      assert length(history) == 3
    end

    test "each required field is necessary and accepts only catalogue tokens", c do
      for field <- FP004Lab.Intake.required(:standard) do
        assert {:ok, event} =
                 FP004Lab.save_intake(c.subject, c.credentials, input(field, "negative"))

        assert event.field == field

        assert {:error, _} =
                 FP004Lab.save_intake(c.subject, c.credentials, input(field, "unapproved"))

        if field not in [:allergy, :intolerance] do
          assert {:error, _} =
                   FP004Lab.save_intake(
                     c.subject,
                     c.credentials,
                     input(field, "prefer_not_to_answer")
                   )
        end
      end

      assert {:ok, %{status: :complete}} = FP004Lab.progress(c.subject, c.credentials, :standard)

      for field <- FP004Lab.Intake.required(:standard) do
        assert {:ok, history} = FP004Lab.history(c.subject, c.credentials)
        [current] = FP004Lab.Intake.current(history, field)

        assert {:ok, _} =
                 FP004Lab.save_intake(
                   c.subject,
                   c.credentials,
                   input(field, nil, %{kind: :retraction, parent_id: current.id})
                 )

        assert {:ok, %{status: :partial}} = FP004Lab.progress(c.subject, c.credentials, :standard)
        assert {:ok, _} = FP004Lab.save_intake(c.subject, c.credentials, input(field, "negative"))

        assert {:ok, %{status: :complete}} =
                 FP004Lab.progress(c.subject, c.credentials, :standard)
      end
    end
  end
end
