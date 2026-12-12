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

      assert error.postgres.constraint == "fp004_lab_activation_subject"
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
