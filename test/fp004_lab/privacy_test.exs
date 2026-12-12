if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.PrivacyTest do
    use ExUnit.Case, async: false
    alias Ecto.Adapters.SQL.Sandbox
    alias NewYou.{FP004Lab, Repo}
    alias NewYou.FP004Lab.{Authority, OrderedRace}

    setup_all do
      FP004Lab.Fixture.migrate()
    end

    setup do
      :ok = Sandbox.checkout(Repo)
      FP004Lab.Fixture.subject()
    end

    test "withdrawal requires a distinct explicit grant and preserves existing history and right",
         c do
      assert {:ok, first} = FP004Lab.write(c.subject, c.credentials, c.input)

      assert {:error, :denied} =
               FP004Lab.withdraw(c.subject, Ecto.UUID.generate(), c.credentials.purpose)

      assert :ok = FP004Lab.withdraw(c.subject, c.owner, c.credentials.purpose)
      assert {:error, :denied} = FP004Lab.withdraw(c.subject, c.owner, c.credentials.purpose)
      assert {:error, :denied} = FP004Lab.history(c.subject, c.credentials)
      assert {:error, :denied} = FP004Lab.rotate(c.subject, c.owner, :purpose)
      assert {:error, :denied} = FP004Lab.grant(c.subject, c.owner, c.credentials.purpose)
      new = Ecto.UUID.generate()
      assert :ok = FP004Lab.grant(c.subject, c.owner, new)
      current = %{c.credentials | purpose: new}
      assert {:error, :denied} = FP004Lab.write(c.subject, c.credentials, c.input)
      assert {:ok, replay} = FP004Lab.write(c.subject, current, c.input)
      assert replay.id == first.id
      assert {:ok, [event]} = FP004Lab.history(c.subject, current)
      assert event.id == first.id
    end

    test "renewing purpose does not restore the previous empty approval", c do
      assert {:ok, old} = FP004Lab.review_empty(c.subject, c.owner)
      assert :ok = FP004Lab.withdraw(c.subject, c.owner, c.credentials.purpose)
      assert {:error, _} = FP004Lab.apply_empty(c.subject, c.owner, old)
      assert :ok = FP004Lab.grant(c.subject, c.owner, Ecto.UUID.generate())
      assert {:error, _} = FP004Lab.apply_empty(c.subject, c.owner, old)
      assert {:ok, fresh} = FP004Lab.review_empty(c.subject, c.owner)
      assert :ok = FP004Lab.apply_empty(c.subject, c.owner, fresh)
    end

    test "a recovered session requires new empty-estate review", c do
      assert {:ok, old} = FP004Lab.review_empty(c.subject, c.owner)
      assert :ok = FP004Lab.close(c.subject, c.owner)
      assert {:ok, receipt} = FP004Lab.recovery_receipt(c.subject, c.owner, true)
      assert {:ok, _session} = FP004Lab.recover(c.subject, c.owner, receipt)
      assert {:error, _} = FP004Lab.apply_empty(c.subject, c.owner, old)
      assert {:ok, fresh} = FP004Lab.review_empty(c.subject, c.owner)
      assert :ok = FP004Lab.apply_empty(c.subject, c.owner, fresh)
    end

    test "regrant rejects another textual representation of a withdrawn UUID", c do
      assert :ok = FP004Lab.withdraw(c.subject, c.owner, c.credentials.purpose)

      assert {:error, :denied} =
               FP004Lab.grant(c.subject, c.owner, String.upcase(c.credentials.purpose))
    end

    test "closure invalidates old session after owner verified recovery without regrant", c do
      assert {:ok, _} = FP004Lab.write(c.subject, c.credentials, c.input)
      assert :ok = FP004Lab.withdraw(c.subject, c.owner, c.credentials.purpose)
      assert :ok = FP004Lab.close(c.subject, c.owner)
      assert {:error, :denied} = FP004Lab.recovery_receipt(c.subject, c.owner, false)
      assert {:ok, receipt} = FP004Lab.recovery_receipt(c.subject, c.owner, true)
      assert {:error, :denied} = FP004Lab.recover(c.subject, Ecto.UUID.generate(), receipt)
      assert {:ok, session} = FP004Lab.recover(c.subject, c.owner, receipt)
      assert {:error, :denied} = FP004Lab.recover(c.subject, c.owner, receipt)
      assert {:error, :denied} = FP004Lab.history(c.subject, c.credentials)
      fresh = %{c.credentials | session: session}
      assert {:error, :denied} = FP004Lab.history(c.subject, fresh)
      purpose = Ecto.UUID.generate()
      assert :ok = FP004Lab.grant(c.subject, c.owner, purpose)
      assert {:ok, [_]} = FP004Lab.history(c.subject, %{fresh | purpose: purpose})
    end

    test "recovery rotates a previously valid session and expires after 30 days", c do
      assert {:ok, _} = FP004Lab.write(c.subject, c.credentials, c.input)
      assert :ok = FP004Lab.close(c.subject, c.owner)
      assert {:error, :denied} = FP004Lab.history(c.subject, c.credentials)
      assert {:ok, receipt} = FP004Lab.recovery_receipt(c.subject, c.owner, true)
      assert {:ok, session} = FP004Lab.recover(c.subject, c.owner, receipt)
      assert {:error, :denied} = FP004Lab.history(c.subject, c.credentials)
      assert {:ok, [_]} = FP004Lab.history(c.subject, %{c.credentials | session: session})
      assert :ok = FP004Lab.close(c.subject, c.owner)
      assert {:ok, pending} = FP004Lab.recovery_receipt(c.subject, c.owner, true)
      require Ash.Query

      authority =
        Authority
        |> Ash.Query.filter(subject_id == ^c.subject)
        |> Ash.read_one!(authorize?: false)

      assert {:ok, _} =
               Ash.update(
                 authority,
                 %{closed_at: DateTime.add(DateTime.utc_now(), -30 * 86_400, :second)},
                 action: :change,
                 authorize?: false
               )

      assert {:error, :denied} = FP004Lab.recovery_receipt(c.subject, c.owner, true)
      assert {:error, :denied} = FP004Lab.recover(c.subject, c.owner, pending)
    end

    test "suppression prevents recovery", c do
      assert :ok = FP004Lab.close(c.subject, c.owner)
      assert {:ok, receipt} = FP004Lab.recovery_receipt(c.subject, c.owner, true)
      assert :ok = FP004Lab.suppress(c.subject, c.owner)
      assert {:error, :denied} = FP004Lab.recover(c.subject, c.owner, receipt)
    end

    test "owner withdrawal is independent of closure order, even after recovery" do
      Sandbox.unboxed_run(Repo, fn ->
        for closure_first <- [true, false] do
          c = FP004Lab.Fixture.subject()
          close = fn -> FP004Lab.close(c.subject, c.owner) end
          withdraw = fn -> FP004Lab.withdraw(c.subject, c.owner, c.credentials.purpose) end
          {first, second} = if closure_first, do: {close, withdraw}, else: {withdraw, close}
          assert {:ok, :ok} = OrderedRace.run(Authority, first, second)
          assert {:ok, token} = FP004Lab.recovery_receipt(c.subject, c.owner, true)
          assert {:ok, session} = FP004Lab.recover(c.subject, c.owner, token)

          assert {:error, :denied} =
                   FP004Lab.history(c.subject, %{c.credentials | session: session})
        end
      end)
    end

    test "withdrawal and effect serialize in both orders" do
      Sandbox.unboxed_run(Repo, fn ->
        for first_withdrawal <- [true, false] do
          c = FP004Lab.Fixture.subject()
          withdrawal = fn -> FP004Lab.withdraw(c.subject, c.owner, c.credentials.purpose) end
          effect = fn -> FP004Lab.write(c.subject, c.credentials, c.input) end

          {first, second} =
            if first_withdrawal, do: {withdrawal, effect}, else: {effect, withdrawal}

          {a, b} = OrderedRace.run(Authority, first, second)

          if first_withdrawal do
            assert a == :ok
            assert b == {:error, :denied}
          else
            assert {:ok, _} = a
            assert b == :ok
          end

          assert {:error, :denied} = FP004Lab.write(c.subject, c.credentials, c.input)
          purpose = Ecto.UUID.generate()
          assert :ok = FP004Lab.grant(c.subject, c.owner, purpose)
          assert {:ok, history} = FP004Lab.history(c.subject, %{c.credentials | purpose: purpose})
          assert length(history) == if(first_withdrawal, do: 0, else: 1)
        end
      end)
    end
  end
end
