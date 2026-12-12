if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.DeletionOrderingTest do
    use ExUnit.Case, async: false
    alias Ecto.Adapters.SQL.Sandbox
    alias NewYou.{FP004Lab, Repo}
    alias NewYou.FP004Lab.{Authority, DeletionRequest, Event, OrderedRace, Representation}

    setup_all do
      FP004Lab.Fixture.migrate()
    end

    setup do
      :ok = Sandbox.checkout(Repo, sandbox: false)

      Map.merge(FP004Lab.Fixture.subject(), %{
        request: Ecto.UUID.generate(),
        copy: Ecto.UUID.generate()
      })
    end

    test "registration invalidates an empty review and prevents a fresh empty approval", c do
      assert {:ok, token} = FP004Lab.review_empty(c.subject, c.owner)

      assert {:ok, {:error, _}} =
               OrderedRace.run(Authority, fn -> register(c) end, fn ->
                 FP004Lab.apply_empty(c.subject, c.owner, token)
               end)

      assert {:error, _} = FP004Lab.review_empty(c.subject, c.owner)
      assert {:ok, _} = request(c)
      elapsed(c)
      assert {:ok, :pending} = execute(c)
    end

    test "an empty retirement ordered first prevents a waiting representation", c do
      assert {:ok, token} = FP004Lab.review_empty(c.subject, c.owner)

      assert {:ok, {:error, _}} =
               OrderedRace.run(
                 Authority,
                 fn -> FP004Lab.apply_empty(c.subject, c.owner, token) end,
                 fn -> register(c) end
               )

      assert is_nil(Ash.get!(Representation, c.copy, authorize?: false, not_found_error?: false))
    end

    test "a purpose withdrawal also fences new ordinary representations", c do
      assert :ok = FP004Lab.withdraw(c.subject, c.owner, c.credentials.purpose)
      assert {:error, _} = register(c)
      assert is_nil(Ash.get!(Representation, c.copy, authorize?: false, not_found_error?: false))
    end

    test "a retained family can be removed when the independent policy ends, without revival",
         c do
      assert {:ok, event} = write(c)
      purpose = Ecto.UUID.generate()

      assert {:ok, 1} =
               FP004Lab.set_policy(
                 c.subject,
                 c.owner,
                 event.id,
                 :restricted,
                 :fixture_basis,
                 purpose,
                 0
               )

      assert {:ok, _} = request(c)
      elapsed(c)
      assert {:ok, :completed} = execute(c)
      assert %{disposition: :restricted} = event(event.id)
      assert {:error, _} = FP004Lab.restricted_history(c.subject, c.owner, event.id, 1, purpose)
      assert {:ok, 2} = remove_policy(c, event.id, 1)
      assert :ok = FP004Lab.dispose(c.subject, c.owner, event.id, 2)
      assert %{disposition: :disposed, value: nil} = event(event.id)
      assert {:ok, :completed} = execute(c)
      assert {:error, _} = write(c)
    end

    test "a committed write must be inventoried by a waiting request", c do
      assert {{:ok, created}, {:ok, accepted}} =
               OrderedRace.run(Authority, fn -> write(c) end, fn -> request(c) end)

      assert {:ok, replay} = request(c)
      assert replay.requested_at == accepted.requested_at
      elapsed(c)
      assert {:ok, :pending} = execute(c)
      assert {:ok, 1} = remove_policy(c, created.id, 0)
      assert {:ok, :completed} = execute(c)
      assert %{disposition: :disposed, value: nil} = event(created.id)
      refute is_nil(stored(c).completed_at)
    end

    test "duplicate requests converge after both replies disappear, without reviving a cancelled request",
         c do
      assert {:reply_lost, :reply_lost} =
               OrderedRace.lose_replies(Authority, fn -> request(c) end, fn -> request(c) end)

      original = stored(c)
      assert {:ok, retried} = request(c)
      assert retried.requested_at == original.requested_at
      assert {:error, _} = request(%{c | request: Ecto.UUID.generate()})
      assert :ok = cancel(c)
      assert {:ok, %{state: :cancelled}} = request(c)
      assert {:error, _} = execute(c)
      assert {:ok, []} = FP004Lab.history(c.subject, c.credentials)
    end

    for operation <- [:write, :register] do
      test "request before #{operation} prevents late work, including after retirement", c do
        later = fn -> if unquote(operation) == :write, do: write(c), else: register(c) end
        assert {{:ok, _}, {:error, _}} = OrderedRace.run(Authority, fn -> request(c) end, later)
        elapsed(c)

        assert {{:ok, :completed}, {:error, _}} =
                 OrderedRace.run(Authority, fn -> execute(c) end, later)

        assert {:error, _} = later.()
      end
    end

    test "a valid cancellation wins against a waiting worker without reviving the request", c do
      assert {:ok, _} = request(c)
      assert {:error, _} = FP004Lab.cancel_deletion(c.subject, c.owner, c.request, false)

      assert {:ok, {:error, _}} =
               OrderedRace.run(Authority, fn -> cancel(c) end, fn -> execute(c) end)

      assert %{state: :cancelled, executed_at: nil} = stored(c)
      assert {:ok, _} = write(c)
    end

    test "an execution ordered first after cutoff denies cancellation while work is pending", c do
      assert :ok = register(c)
      assert {:ok, _} = request(c)
      elapsed(c)

      assert {{:ok, :pending}, {:error, _}} =
               OrderedRace.run(Authority, fn -> execute(c) end, fn -> cancel(c) end)

      assert %{state: :pending, cancelled_at: nil} = stored(c)
      assert {:error, _} = write(c)
    end

    test "an earlier representation keeps execution pending until the matching owner proof arrives",
         c do
      assert {:ok, {:ok, _}} =
               OrderedRace.run(Authority, fn -> register(c) end, fn -> request(c) end)

      elapsed(c)
      assert {:ok, :pending} = execute(c)
      started = stored(c).executed_at
      refute is_nil(started)
      assert {:error, _} = cancel(c)

      assert {:error, _} =
               FP004Lab.ack_representation(c.subject, Ecto.UUID.generate(), c.request, c.copy, 1)

      assert {:ok, :pending} = execute(c)
      assert stored(c).executed_at == started
      assert :ok = FP004Lab.ack_representation(c.subject, c.owner, c.request, c.copy, 1)

      assert {:ok, :pending} = execute(c)

      assert :ok =
               FP004Lab.dispose_representation(c.subject, c.owner, c.request, c.copy, 1, :retired)

      assert %{status: :retired, payload: nil} =
               Ash.get!(Representation, c.copy, authorize?: false)

      assert {:reply_lost, :reply_lost} =
               OrderedRace.lose_replies(Authority, fn -> execute(c) end, fn -> execute(c) end)

      terminal = stored(c)
      assert terminal.state == :completed

      assert %{retired: true, suppressed: true} =
               Ash.get!(Authority, terminal.authority_id, authorize?: false)

      assert :ok = FP004Lab.invalidate_review(c.subject, c.owner)
      assert {:error, _} = FP004Lab.execute_deletion(c.subject, Ecto.UUID.generate(), c.request)
      assert {:ok, :completed} = execute(c)
      assert stored(c).completed_at == terminal.completed_at
      other = FP004Lab.Fixture.subject()
      assert {:error, _} = request(Map.put(other, :request, c.request))
      assert {:error, _} = FP004Lab.history(c.subject, other.credentials)
      assert {:ok, []} = FP004Lab.history(other.subject, other.credentials)
      assert {:ok, _} = write(other)
    end

    test "an uncommitted request or execution has no externally visible consequences after rollback",
         c do
      assert {:ok, created} = write(c)
      assert {:ok, 1} = remove_policy(c, created.id, 0)
      rollback(fn -> assert {:ok, _} = request(c) end)
      assert {:ok, [_]} = FP004Lab.history(c.subject, c.credentials)

      assert is_nil(
               Ash.get!(DeletionRequest, c.request, authorize?: false, not_found_error?: false)
             )

      assert {:ok, _} = request(c)
      elapsed(c)
      rollback(fn -> assert {:ok, :completed} = execute(c) end)
      assert %{state: :requested, executed_at: nil} = stored(c)
      assert %{disposition: :active, value: "synthetic-a"} = event(created.id)
      assert {:ok, :completed} = execute(c)
    end

    test "a hold committing first defers its family but cannot stall the unheld sibling", c do
      assert {:ok, a} = write(c)
      assert {:ok, b} = write(%{c | input: %{c.input | operation_id: Ecto.UUID.generate()}})
      for id <- [a.id, b.id], do: assert({:ok, 1} = remove_policy(c, id, 0))
      assert {:ok, _} = request(c)
      elapsed(c)

      hold = fn ->
        FP004Lab.place_hold(
          c.subject,
          c.owner,
          a.id,
          :fixture_review,
          Ecto.UUID.generate(),
          DateTime.add(DateTime.utc_now(), 1, :day)
        )
      end

      assert {{:ok, id}, {:ok, :pending}} = OrderedRace.run(Authority, hold, fn -> execute(c) end)
      assert %{disposition: :deferred} = event(a.id)
      assert %{disposition: :disposed} = event(b.id)
      assert :ok = FP004Lab.release_hold(c.subject, c.owner, id)

      assert {{:ok, :completed}, {:error, _}} =
               OrderedRace.run(Authority, fn -> execute(c) end, hold)

      assert %{disposition: :disposed} = event(a.id)
    end

    defp rollback(effect) do
      assert {:error, _} =
               Ash.transact(Authority, fn ->
                 effect.()
                 {:error, :fixture_rollback}
               end)
    end

    defp elapsed(c) do
      assert :ok =
               FP004Lab.confirm_inventory(c.subject, c.owner, c.request, 1, stored(c).copy_ids)

      Ash.update!(stored(c), %{requested_at: DateTime.add(DateTime.utc_now(), -15, :day)},
        action: :age_fixture,
        authorize?: false
      )
    end

    defp stored(c), do: Ash.get!(DeletionRequest, c.request, authorize?: false)
    defp event(id), do: Ash.get!(Event, id, authorize?: false)
    defp write(c), do: FP004Lab.write(c.subject, c.credentials, c.input)
    defp request(c), do: FP004Lab.request_deletion(c.subject, c.owner, c.request, true)
    defp cancel(c), do: FP004Lab.cancel_deletion(c.subject, c.owner, c.request, true)
    defp execute(c), do: FP004Lab.execute_deletion(c.subject, c.owner, c.request)
    defp register(c), do: FP004Lab.register_representation(c.subject, c.owner, c.copy)

    defp remove_policy(c, id, prior),
      do: FP004Lab.set_policy(c.subject, c.owner, id, :remove, :fixture_basis, nil, prior)
  end
end
