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

      assert {:ok, _} = FP004Lab.save_intake(c.subject, c.credentials, input(:height, "negative"))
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
                   input(field, "negative", %{kind: :retraction, parent_id: current.id})
                 )

        assert {:ok, %{status: :partial}} = FP004Lab.progress(c.subject, c.credentials, :standard)
        assert {:ok, _} = FP004Lab.save_intake(c.subject, c.credentials, input(field, "negative"))

        assert {:ok, %{status: :complete}} =
                 FP004Lab.progress(c.subject, c.credentials, :standard)
      end
    end
  end
end
