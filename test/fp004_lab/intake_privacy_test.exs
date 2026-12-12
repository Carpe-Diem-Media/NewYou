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
      assert :ok = FP004Lab.close(c.subject, c.owner)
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
      assert replay.id == saved.id
      assert {:ok, [_]} = FP004Lab.history(c.subject, current)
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

    defp progress(c, credentials), do: FP004Lab.progress(c.subject, credentials, :standard)
    defp save(c, credentials), do: FP004Lab.save_intake(c.subject, credentials, c.answer)
    defp withdraw(c), do: FP004Lab.withdraw(c.subject, c.owner, c.credentials.purpose)
  end
end
