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
        assert {:ok, replay} = save.(base)
        assert replay.id == hd(history).id
      end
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
                       input(:conditional_detail, "negative")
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

            writer
          end)
        end)

      refute Task.await(writer) == reader
      assert {:ok, %{status: :partial}} = FP004Lab.progress(c.subject, c.credentials, :standard)

      assert {:ok, _} =
               FP004Lab.save_intake(
                 c.subject,
                 c.credentials,
                 input(:conditional_detail, "present")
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
                 input(:conditional_detail, "negative")
               )

      assert {:ok, %{status: :partial}} = FP004Lab.progress(c.subject, c.credentials, :standard)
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
