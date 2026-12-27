if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.IntakePrivacyTest do
    use ExUnit.Case, async: false

    alias Ecto.Adapters.SQL.Sandbox
    alias NewYou.{FP004Lab, Repo}
    alias NewYou.FP004Lab.{Authority, OrderedRace}

    setup_all do
      FP004Lab.Fixture.migrate()
    end

    setup do
      :ok = Sandbox.checkout(Repo, sandbox: false)
      c = FP004Lab.Fixture.subject()
      answer = Map.merge(c.input, %{field: :allergy, value: "negative"})
      Map.put(c, :answer, answer)
    end

    test "withdrawal survives recovery and a newly permitted session cannot reuse the previous purpose",
         c do
      assert {:ok, saved} = save(c, c.credentials)
      assert {:ok, %{status: :partial}} = progress(c, c.credentials)
      assert :ok = withdraw(c)
      assert :ok = FP004Lab.close(c.subject, c.owner, c.credentials.session)
      assert {:ok, receipt} = FP004Lab.recovery_receipt(c.subject, c.owner, true)
      assert {:ok, session} = FP004Lab.recover(c.subject, c.owner, receipt)
      recovered = %{c.credentials | session: session}

      for stale <- [c.credentials, recovered] do
        assert {:error, _} = progress(c, stale)
        assert {:error, _} = save(c, stale)
      end

      purpose = Ecto.UUID.generate()
      assert :ok = FP004Lab.grant(c.subject, c.owner, purpose)
      assert {:error, _} = progress(c, %{c.credentials | purpose: purpose})
      current = %{recovered | purpose: purpose}
      assert {:ok, %{status: :partial}} = progress(c, current)
      assert {:ok, replay} = save(c, current)
      assert replay == saved

      assert {:error, :replay_mismatch} =
               FP004Lab.save_intake(c.subject, current, %{c.answer | field: :intolerance})

      next = save_second(%{c | credentials: current})
      assert next.reviewed_generation == saved.reviewed_generation
      assert next.right_ref == saved.right_ref
      refute next.session_ref == saved.session_ref
      refute next.purpose_ref == saved.purpose_ref
      assert {:ok, [^saved, ^next]} = FP004Lab.history(c.subject, current)
    end

    test "a withdrawal committing first fences a waiting intake save", c do
      assert {:ok, {:error, _}} =
               OrderedRace.run(Authority, fn -> withdraw(c) end, fn -> save(c, c.credentials) end)

      fresh = Ecto.UUID.generate()
      assert :ok = FP004Lab.grant(c.subject, c.owner, fresh)
      assert {:ok, []} = FP004Lab.history(c.subject, %{c.credentials | purpose: fresh})
    end

    test "a prior accepted intake save gives no future read or replay authority", c do
      assert {{:ok, _}, :ok} =
               OrderedRace.run(Authority, fn -> save(c, c.credentials) end, fn -> withdraw(c) end)

      assert {:error, _} = progress(c, c.credentials)
      assert {:error, _} = save(c, c.credentials)
    end

    test "the waiting progress reader must revalidate after withdrawal", c do
      assert {:ok, _} = save(c, c.credentials)

      assert {:ok, {:error, _}} =
               OrderedRace.run(Authority, fn -> withdraw(c) end, fn ->
                 progress(c, c.credentials)
               end)
    end

    test "withdrawal serializes against a fresh grant and stale withdrawal cannot cancel it", c do
      assert {:ok, first} = save(c, c.credentials)
      second = save_second(c)
      fresh = Ecto.UUID.generate()
      grant = fn -> FP004Lab.grant(c.subject, c.owner, fresh) end
      assert {:ok, :ok} = OrderedRace.run(Authority, fn -> withdraw(c) end, grant)
      assert {:error, :denied} = withdraw(c)
      assert {:error, :denied} = progress(c, c.credentials)
      current = %{c.credentials | purpose: fresh}
      assert_history(c, current, first, second)
      assert :ok = FP004Lab.withdraw(c.subject, c.owner, fresh)
      assert {:error, :denied} = grant.()
      assert {:error, :denied} = progress(c, current)
      next = Ecto.UUID.generate()
      assert :ok = FP004Lab.grant(c.subject, c.owner, next)
      assert_history(c, %{current | purpose: next}, first, second)
    end

    test "a grant committing first fences a waiting withdrawal of the old purpose", c do
      assert {:ok, first} = save(c, c.credentials)
      second = save_second(c)
      fresh = Ecto.UUID.generate()
      grant = fn -> FP004Lab.grant(c.subject, c.owner, fresh) end
      assert {:error, :denied} = grant.()
      assert :ok = withdraw(c)
      assert {:ok, {:error, :denied}} = OrderedRace.run(Authority, grant, fn -> withdraw(c) end)
      current = %{c.credentials | purpose: fresh}
      assert {:error, :denied} = progress(c, c.credentials)
      assert_history(c, current, first, second)
    end

    test "a waiting old session cannot append an answer after recovery", c do
      assert {:ok, first} = save(c, c.credentials)
      second = save_second(c)
      :ok = FP004Lab.close(c.subject, c.owner, c.credentials.session)
      {:ok, receipt} = FP004Lab.recovery_receipt(c.subject, c.owner, true)
      recover = fn -> FP004Lab.recover(c.subject, c.owner, receipt) end
      answer = %{c.answer | field: :condition, operation_id: Ecto.UUID.generate()}
      stale = fn -> FP004Lab.save_intake(c.subject, c.credentials, answer) end
      assert {{:ok, session}, {:error, :denied}} = OrderedRace.run(Authority, recover, stale)
      assert {:error, :denied} = progress(c, c.credentials)
      assert_history(c, %{c.credentials | session: session}, first, second)
    end

    defp save_second(c) do
      answer = %{c.answer | field: :medication, operation_id: Ecto.UUID.generate()}
      {:ok, second} = FP004Lab.save_intake(c.subject, c.credentials, answer)
      second
    end

    defp assert_history(c, current, first, second) do
      assert {:ok, %{status: :partial}} = progress(c, current)

      assert {:ok, [%{id: a, version: 1}, %{id: b, version: 2}]} =
               FP004Lab.history(c.subject, current)

      assert {a, b} == {first.id, second.id}
    end

    defp progress(c, credentials), do: FP004Lab.progress(c.subject, credentials, :standard)
    defp save(c, credentials), do: FP004Lab.save_intake(c.subject, credentials, c.answer)
    defp withdraw(c), do: FP004Lab.withdraw(c.subject, c.owner, c.credentials.purpose)
  end
end
