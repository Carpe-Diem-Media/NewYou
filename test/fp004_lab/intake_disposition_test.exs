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
               save(c, %{trigger | operation_id: Ecto.UUID.generate(), field: :conditional_detail})

      assert :ok = FP004Lab.release_hold(c.subject, c.owner, hold)
      assert :ok = dispose(%{c | family: first.id})

      assert %{value: nil, field: nil, disposition: :disposed} =
               Ash.get!(Event, first.id, authorize?: false)

      assert {:error, _} = save(c, trigger)
      assert {:ok, [_]} = FP004Lab.history(c.subject, c.credentials)
    end

    defp save(c, input), do: FP004Lab.save_intake(c.subject, c.credentials, input)
    defp dispose(c), do: FP004Lab.dispose(c.subject, c.owner, c.family, 1)
  end
end
