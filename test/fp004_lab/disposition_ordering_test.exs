if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.DispositionOrderingTest do
    use ExUnit.Case, async: false
    alias Ecto.Adapters.SQL.Sandbox
    alias NewYou.{FP004Lab, Repo}
    alias NewYou.FP004Lab.{Authority, Event, OrderedRace, Policy}
    require Ash.Query

    setup_all do
      FP004Lab.Fixture.migrate()
    end

    setup do
      :ok = Sandbox.checkout(Repo, sandbox: false)
      c = FP004Lab.Fixture.subject()
      assert {:ok, first} = FP004Lab.write(c.subject, c.credentials, c.input)

      c =
        Map.merge(c, %{
          family: first.id,
          purpose: Ecto.UUID.generate(),
          hold: Ecto.UUID.generate(),
          review: DateTime.add(DateTime.utc_now(), 1, :day)
        })

      assert {:ok, 1} = set(c, :remove, 0)
      c
    end

    for first <- [:hold, :policy] do
      test "#{first} commits protection before the other decision and survives reply loss", c do
        decisions = %{hold: fn -> hold(c) end, policy: fn -> set(c, :restricted, 1) end}
        {first, rest} = Map.pop!(decisions, unquote(first))
        [second] = Map.values(rest)
        assert {:ok, [_]} = FP004Lab.history(c.subject, c.credentials)

        assert {:reply_lost, :reply_lost} = OrderedRace.lose_replies(Authority, first, second)
        assert %{disposition: :protected, value: "synthetic-a"} = stored(c)
        assert {:ok, []} = FP004Lab.history(c.subject, c.credentials)
        assert {:error, :denied} = FP004Lab.write(c.subject, c.credentials, c.input)
        assert {:ok, :deferred} = FP004Lab.dispose(c.subject, c.owner, c.family, 2)
        assert :ok = FP004Lab.release_hold(c.subject, c.owner, c.hold)
        assert :ok = FP004Lab.dispose(c.subject, c.owner, c.family, 2)

        assert {:ok, [_]} =
                 FP004Lab.restricted_history(c.subject, c.owner, c.family, 2, c.purpose)
      end
    end

    test "rolling back protection restores ordinary access and both owner decisions", c do
      assert {:error, _} =
               Ash.transact(Authority, fn ->
                 assert {:ok, _} = hold(c)
                 assert {:ok, 2} = set(c, :restricted, 1)
                 assert {:ok, []} = FP004Lab.history(c.subject, c.credentials)
                 {:error, "synthetic rollback"}
               end)

      assert {:ok, [_]} = FP004Lab.history(c.subject, c.credentials)
      assert {:error, :denied} = FP004Lab.release_hold(c.subject, c.owner, c.hold)
      assert :ok = dispose(c)
    end

    test "a superseding policy ordered first denies the pending command and its replay", c do
      assert {{:ok, 2}, {:error, _}} =
               OrderedRace.run(Authority, fn -> set(c, :restricted, 1) end, fn -> dispose(c) end)

      assert {:error, _} = set(c, :remove, 0)
      assert {:error, _} = dispose(c)
      assert :ok = FP004Lab.dispose(c.subject, c.owner, c.family, 2)
      assert {:ok, [_]} = FP004Lab.restricted_history(c.subject, c.owner, c.family, 2, c.purpose)

      history =
        Policy
        |> Ash.Query.filter(family_id == ^c.family)
        |> Ash.Query.sort(version: :asc)
        |> Ash.read!(authorize?: false)

      assert Enum.map(history, &{&1.version, &1.mode}) == [{1, :remove}, {2, :restricted}]
      assert :ok = FP004Lab.suppress(c.subject, c.owner)
      assert {:error, _} = FP004Lab.restricted_history(c.subject, c.owner, c.family, 2, c.purpose)
    end

    test "a hold ordered first defers removal and retries do not multiply or revive it", c do
      assert {{:ok, id}, {:ok, :deferred}} =
               OrderedRace.run(Authority, fn -> hold(c) end, fn -> dispose(c) end)

      assert id == c.hold
      assert {:ok, ^id} = hold(c)
      assert {:error, _} = hold(%{c | review: DateTime.add(c.review, 1, :day)})
      assert {:error, _} = FP004Lab.release_hold(c.subject, Ecto.UUID.generate(), id)
      assert :ok = FP004Lab.release_hold(c.subject, c.owner, id)
      assert {:error, _} = hold(c)
      assert :ok = dispose(c)
      assert %{value: nil, disposition: :disposed} = stored(c)
    end

    for late <- [:hold, :policy] do
      test "disposal ordered before #{late} cannot be undone after reply loss", c do
        update = fn -> if unquote(late) == :hold, do: hold(c), else: set(c, :restricted, 1) end

        remove = fn ->
          :ok = dispose(c)
          {:ok, :committed}
        end

        assert {:reply_lost, {:error, _}} = OrderedRace.lose_replies(Authority, remove, update)
        assert {:ok, :already_disposed} = dispose(c)
        assert %{value: nil, disposition: :disposed, disposition_version: 1} = stored(c)
        assert {:error, _} = FP004Lab.write(c.subject, c.credentials, c.input)
        assert {:ok, []} = FP004Lab.history(c.subject, c.credentials)
      end
    end

    test "a root tombstone cannot certify a live or differently versioned correction", c do
      assert {:ok, child} =
               FP004Lab.write(
                 c.subject,
                 c.credentials,
                 Map.merge(c.input, %{
                   parent_id: c.family,
                   kind: :correction,
                   operation_id: Ecto.UUID.generate()
                 })
               )

      terminal = %{
        disposition: :disposed,
        disposition_version: 1,
        disposed_at: DateTime.utc_now(),
        value: nil,
        field: nil
      }

      Ash.update!(stored(c), terminal, action: :disposition, authorize?: false)
      assert stored(c).disposition == :disposed
      assert {:error, :denied} = dispose(c)
      assert %{disposition: :active, value: "synthetic-a"} = stored(%{c | family: child.id})

      Ash.update!(child, %{terminal | disposition_version: 2},
        action: :disposition,
        authorize?: false
      )

      assert {:error, :denied} = dispose(c)
      assert stored(%{c | family: child.id}).disposition_version == 2
    end

    test "a failed transaction commits neither terminal state nor partial content removal", c do
      correction =
        Map.merge(c.input, %{
          parent_id: c.family,
          kind: :correction,
          operation_id: Ecto.UUID.generate()
        })

      assert {:ok, second} = FP004Lab.write(c.subject, c.credentials, correction)

      assert {:error, _} =
               Ash.transact(Authority, fn ->
                 assert :ok = dispose(c)
                 assert {:ok, []} = FP004Lab.history(c.subject, c.credentials)
                 {:error, "synthetic rollback"}
               end)

      assert {:ok, [first, later]} = FP004Lab.history(c.subject, c.credentials)
      assert first.id == c.family and later.id == second.id
      assert first.value == c.input.value and later.value == correction.value

      for id <- [first.id, later.id] do
        assert %{disposition: :active, disposition_version: nil, disposed_at: nil} =
                 stored(%{c | family: id})
      end

      assert :ok = dispose(c)
      assert is_nil(stored(c).value)
      assert is_nil(stored(%{c | family: second.id}).value)
    end

    defp stored(c), do: Ash.get!(Event, c.family, authorize?: false)
    defp dispose(c), do: FP004Lab.dispose(c.subject, c.owner, c.family, 1)

    defp hold(c),
      do: FP004Lab.place_hold(c.subject, c.owner, c.family, :fixture_review, c.hold, c.review)

    defp set(c, mode, expected) do
      FP004Lab.set_policy(
        c.subject,
        c.owner,
        c.family,
        mode,
        :fixture_basis,
        if(mode == :restricted, do: c.purpose),
        expected
      )
    end
  end
end
