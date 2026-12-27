if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.IntakeDispositionTest do
    use ExUnit.Case, async: false
    alias Ecto.Adapters.SQL.Sandbox
    alias NewYou.{FP004Lab, Repo}
    alias NewYou.FP004Lab.{Authority, Event, OrderedRace}

    setup_all do
      FP004Lab.Fixture.migrate()
    end

    setup do
      :ok = Sandbox.checkout(Repo, sandbox: false)
      c = FP004Lab.Fixture.subject()
      answer = Map.merge(c.input, %{field: :allergy, value: "present"})
      assert {:ok, event} = FP004Lab.save_intake(c.subject, c.credentials, answer)
      Map.merge(c, %{answer: answer, family: event.id, basis: Ecto.UUID.generate()})
    end

    test "a hold without a policy excludes the answer before a waiting replay", c do
      hold = fn ->
        FP004Lab.place_hold(
          c.subject,
          c.owner,
          c.family,
          :fixture_review,
          Ecto.UUID.generate(),
          DateTime.add(DateTime.utc_now(), 1, :day)
        )
      end

      assert {{:ok, id}, {:error, :denied}} =
               OrderedRace.run(Authority, hold, fn -> save(c, c.answer) end)

      assert {:ok, []} = FP004Lab.history(c.subject, c.credentials)
      assert {:ok, %{fields: fields}} = FP004Lab.progress(c.subject, c.credentials, :standard)
      assert fields.allergy == :missing
      assert :ok = FP004Lab.release_hold(c.subject, c.owner, id)
      assert {:error, :denied} = save(c, c.answer)
    end

    test "a restricted answer cannot complete a resumed form or leak through a waiting retry",
         c do
      for field <- FP004Lab.Intake.required(:standard) -- [:allergy] do
        assert {:ok, _} = save(c, %{c.answer | operation_id: Ecto.UUID.generate(), field: field})
      end

      assert {:ok, %{status: :complete}} = FP004Lab.progress(c.subject, c.credentials, :standard)

      assert {:ok, 1} =
               FP004Lab.set_policy(
                 c.subject,
                 c.owner,
                 c.family,
                 :restricted,
                 :fixture_basis,
                 c.basis,
                 0
               )

      assert {:ok, %{status: :partial, fields: fields}} =
               FP004Lab.progress(c.subject, c.credentials, :standard)

      assert fields.allergy == :missing
      assert {:error, :denied} = save(c, c.answer)

      assert {:ok, {:error, _}} =
               OrderedRace.run(Authority, fn -> dispose(c) end, fn -> save(c, c.answer) end)

      assert {:ok, %{status: :partial}} = FP004Lab.progress(c.subject, c.credentials, :standard)
      assert {:ok, [_]} = FP004Lab.restricted_history(c.subject, c.owner, c.family, 1, c.basis)

      assert {:error, _} =
               save(
                 c,
                 Map.merge(c.answer, %{
                   operation_id: Ecto.UUID.generate(),
                   kind: :correction,
                   parent_id: c.family
                 })
               )

      assert :ok = FP004Lab.withdraw(c.subject, c.owner, c.credentials.purpose)
      assert {:error, _} = FP004Lab.progress(c.subject, c.credentials, :standard)
      assert :ok = FP004Lab.suppress(c.subject, c.owner)
      assert {:error, _} = FP004Lab.restricted_history(c.subject, c.owner, c.family, 1, c.basis)
    end

    test "a deferred condition cannot admit another detail and disposition erases its category",
         c do
      trigger = %{c.answer | operation_id: Ecto.UUID.generate(), field: :conditional_trigger}
      assert {:ok, first} = save(c, trigger)

      assert {:ok, 1} =
               FP004Lab.set_policy(c.subject, c.owner, first.id, :remove, :fixture_basis, nil, 0)

      assert {:ok, hold} =
               FP004Lab.place_hold(
                 c.subject,
                 c.owner,
                 first.id,
                 :fixture_review,
                 Ecto.UUID.generate(),
                 DateTime.add(DateTime.utc_now(), 1, :day)
               )

      assert {:ok, :deferred} = dispose(%{c | family: first.id})

      assert {:error, _} =
               save(
                 c,
                 Map.merge(trigger, %{
                   operation_id: Ecto.UUID.generate(),
                   field: :conditional_detail,
                   activation_id: first.id
                 })
               )

      assert :ok = FP004Lab.release_hold(c.subject, c.owner, hold)
      assert :ok = dispose(%{c | family: first.id})

      assert %{value: nil, field: nil, disposition: :disposed} =
               Ash.get!(Event, first.id, authorize?: false)

      assert {:error, _} = save(c, trigger)
      assert {:ok, [_]} = FP004Lab.history(c.subject, c.credentials)
    end

    test "an intake correction committed first is included in removal", c do
      assert {:ok, 1} =
               FP004Lab.set_policy(c.subject, c.owner, c.family, :remove, :fixture_basis, nil, 0)

      edit =
        Map.merge(c.answer, %{
          operation_id: Ecto.UUID.generate(),
          kind: :correction,
          parent_id: c.family
        })

      assert {{:ok, child}, :ok} =
               OrderedRace.run(Authority, fn -> save(c, edit) end, fn -> dispose(c) end)

      for id <- [c.family, child.id] do
        assert %{disposition: :disposed, value: nil, field: nil} =
                 Ash.get!(Event, id, authorize?: false)
      end

      assert {:error, :denied} = save(c, %{edit | value: "negative"})
    end

    test "only a fresh detail completes an independent active trigger", c do
      for field <- FP004Lab.Intake.required(:standard) -- [:allergy] do
        assert {:ok, _} = save(c, %{c.answer | operation_id: Ecto.UUID.generate(), field: field})
      end

      trigger = %{c.answer | operation_id: Ecto.UUID.generate(), field: :conditional_trigger}
      detail = %{trigger | operation_id: Ecto.UUID.generate(), field: :conditional_detail}
      assert {:ok, old} = save(c, trigger)
      assert {:ok, prior} = save(c, Map.put(detail, :activation_id, old.id))
      assert {:ok, current} = save(c, %{trigger | operation_id: Ecto.UUID.generate()})

      assert {:ok, 1} =
               FP004Lab.set_policy(c.subject, c.owner, old.id, :remove, :fixture_basis, nil, 0)

      assert :ok = dispose(%{c | family: old.id})
      assert {:ok, history} = FP004Lab.history(c.subject, c.credentials)
      assert [eligible] = FP004Lab.Intake.current(history, :conditional_trigger)
      assert eligible.id == current.id
      assert {:error, :denied} = save(c, trigger)

      assert {:error, :denied} =
               save(
                 c,
                 Map.merge(trigger, %{
                   operation_id: Ecto.UUID.generate(),
                   kind: :correction,
                   parent_id: old.id
                 })
               )

      assert {:ok, %{status: :partial}} = FP004Lab.progress(c.subject, c.credentials, :standard)

      assert {:ok, _} =
               save(
                 c,
                 Map.merge(detail, %{
                   operation_id: Ecto.UUID.generate(),
                   activation_id: current.id
                 })
               )

      assert {:ok, %{status: :complete}} = FP004Lab.progress(c.subject, c.credentials, :standard)

      assert {:ok, 1} =
               FP004Lab.set_policy(c.subject, c.owner, prior.id, :remove, :fixture_basis, nil, 0)

      assert :ok = dispose(%{c | family: prior.id})

      assert %{disposition: :disposed, activation_id: nil, field: nil, value: nil} =
               Ash.get!(Event, prior.id, authorize?: false)
    end

    for mode <- [:remove, :restricted] do
      test "retiring a competing family keeps the reopened detail in #{mode}", c do
        trigger = %{c.answer | operation_id: Ecto.UUID.generate(), field: :conditional_trigger}
        assert {:ok, first} = save(c, trigger)

        stale =
          Map.merge(trigger, %{
            operation_id: Ecto.UUID.generate(),
            field: :conditional_detail,
            activation_id: first.id
          })

        assert {:ok, _} = save(c, stale)
        rival = %{trigger | operation_id: Ecto.UUID.generate(), value: "negative"}
        assert {:ok, competing} = save(c, rival)

        assert {:ok, reopened} =
                 save(
                   c,
                   Map.merge(rival, %{
                     operation_id: Ecto.UUID.generate(),
                     kind: :retraction,
                     value: nil,
                     parent_id: competing.id
                   })
                 )

        fresh = %{
          stale
          | operation_id: Ecto.UUID.generate(),
            activation_id: reopened.id,
            value: "unknown"
        }

        assert {:ok, _} = save(c, fresh)
        purpose = if unquote(mode) == :restricted, do: c.basis

        assert {:ok, 1} =
                 FP004Lab.set_policy(
                   c.subject,
                   c.owner,
                   competing.id,
                   unquote(mode),
                   :fixture_basis,
                   purpose,
                   0
                 )

        assert :ok = dispose(%{c | family: competing.id})

        assert {:ok, %{activation_id: epoch, fields: %{conditional_detail: "unknown"}}} =
                 FP004Lab.progress(c.subject, c.credentials, :standard)

        assert epoch == reopened.id
        assert {:ok, before} = FP004Lab.history(c.subject, c.credentials)
        assert {:error, :invalid_lineage} = save(c, %{stale | operation_id: Ecto.UUID.generate()})
        assert {:ok, ^before} = FP004Lab.history(c.subject, c.credentials)
      end
    end

    test "removing the newest competing trigger cannot restore a stale form", c do
      trigger = %{c.answer | operation_id: Ecto.UUID.generate(), field: :conditional_trigger}
      assert {:ok, first} = save(c, trigger)

      detail =
        Map.merge(trigger, %{
          operation_id: Ecto.UUID.generate(),
          field: :conditional_detail,
          activation_id: first.id
        })

      assert {:ok, _} = save(c, detail)
      assert {:ok, rival} = save(c, %{trigger | operation_id: Ecto.UUID.generate()})

      assert {:ok, 1} =
               FP004Lab.set_policy(c.subject, c.owner, rival.id, :remove, :fixture_basis, nil, 0)

      assert :ok = dispose(%{c | family: rival.id})

      assert {:ok, %{activation_id: nil, unresolved: pending}} =
               FP004Lab.progress(c.subject, c.credentials, :standard)

      assert :conditional_trigger in pending
      assert {:error, :invalid_lineage} = save(c, %{detail | operation_id: Ecto.UUID.generate()})

      assert {:ok, renewed} =
               save(
                 c,
                 Map.merge(trigger, %{
                   operation_id: Ecto.UUID.generate(),
                   kind: :correction,
                   parent_id: first.id
                 })
               )

      assert {:ok, _} =
               save(c, %{detail | operation_id: Ecto.UUID.generate(), activation_id: renewed.id})
    end

    defp save(c, input), do: FP004Lab.save_intake(c.subject, c.credentials, input)
    defp dispose(c), do: FP004Lab.dispose(c.subject, c.owner, c.family, 1)
  end
end
