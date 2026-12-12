if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.OrderingTest do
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

    test "simultaneous equivalent submissions return one committed observation", c do
      save = fn -> save(c, c.input) end
      assert {{:ok, first}, {:ok, replay}} = OrderedRace.run(Authority, save, save)
      assert replay.id == first.id
      assert replay.known_at == first.known_at
      assert {:ok, [only]} = history(c)
      assert only.id == first.id
    end

    test "an operation cannot take a new payload while its commit is in flight", c do
      changed = %{c.input | value: "synthetic-b"}

      assert {{:ok, original}, {:error, _}} =
               OrderedRace.run(Authority, fn -> save(c, c.input) end, fn -> save(c, changed) end)

      assert {:ok, [only]} = history(c)
      assert only.id == original.id
      assert only.value == c.input.value
    end

    for {early, late} <- [{"synthetic-a", "synthetic-b"}, {"synthetic-b", "synthetic-a"}] do
      test "competing corrections from one stale base, first #{early}", c do
        assert {:ok, base} = save(c, %{c.input | value: "synthetic"})

        first =
          Map.merge(c.input, %{
            kind: :correction,
            parent_id: base.id,
            operation_id: Ecto.UUID.generate(),
            value: unquote(early)
          })

        late = %{first | operation_id: Ecto.UUID.generate(), value: unquote(late)}

        assert {:reply_lost, {:error, _}} =
                 OrderedRace.lose_replies(Authority, fn -> save(c, first) end, fn ->
                   save(c, late)
                 end)

        assert {:ok, [_, accepted]} = history(c)
        assert accepted.parent_id == base.id and accepted.operation_id == first.operation_id
        assert {:ok, replay} = save(c, first)
        assert replay.id == accepted.id and replay.known_at == accepted.known_at
        assert {:error, _} = save(c, %{first | value: late.value})
        assert {:error, _} = save(c, late)
        assert {:ok, [_, ^accepted]} = history(c)
      end

      test "opposing submissions preserve both observations, first #{early}", c do
        a = %{c.input | value: unquote(early)}
        b = %{c.input | value: unquote(late), operation_id: Ecto.UUID.generate()}

        assert {:ok, []} = history(c)

        assert {:reply_lost, :reply_lost} =
                 OrderedRace.lose_replies(Authority, fn -> save(c, a) end, fn -> save(c, b) end)

        assert {:ok, [one, two]} = history(c)
        assert one.id != two.id
        assert [one.operation_id, two.operation_id] == [a.operation_id, b.operation_id]
        assert [one.value, two.value] == [a.value, b.value]

        for {request, original, altered} <- [{a, one, b.value}, {b, two, a.value}] do
          assert {:ok, replay} = save(c, request)
          assert replay.id == original.id and replay.known_at == original.known_at
          assert {:error, _} = save(c, %{request | value: altered})
        end

        assert {:ok, [^one, ^two]} = history(c)
        assert {:error, _} = FP004Lab.review_empty(c.subject, c.owner)
      end
    end

    test "suppression wins against a waiting write, even on exact retry", c do
      save = fn -> save(c, c.input) end

      assert {:ok, {:error, _}} =
               OrderedRace.run(Authority, fn -> FP004Lab.suppress(c.subject, c.owner) end, save)

      assert {:error, _} = save.()
      assert {:error, _} = history(c)
    end

    test "a committed write followed by suppression cannot be recovered by replay", c do
      save = fn -> save(c, c.input) end

      assert {{:ok, _}, :ok} =
               OrderedRace.run(Authority, save, fn -> FP004Lab.suppress(c.subject, c.owner) end)

      assert {:error, _} = save.()
      assert {:error, _} = history(c)
    end

    test "suppression prevents disclosure to an already waiting reader", c do
      assert {:ok, _} = save(c, c.input)

      assert {:ok, {:error, _}} =
               OrderedRace.run(Authority, fn -> FP004Lab.suppress(c.subject, c.owner) end, fn ->
                 history(c)
               end)
    end

    for action <- [:read, :retry] do
      test "a committed #{action} precedes suppression and cannot repeat", c do
        assert {:ok, first} = save(c, c.input)
        attempt = fn -> access(c, unquote(action)) end

        assert {{:ok, id}, :ok} =
                 OrderedRace.run(Authority, attempt, fn ->
                   FP004Lab.suppress(c.subject, c.owner)
                 end)

        assert id == first.id
        assert {:error, _} = attempt.()
      end
    end

    test "a waiting retry of a committed observation must recheck suppression", c do
      assert {:ok, _} = save(c, c.input)

      assert {:ok, {:error, _}} =
               OrderedRace.run(Authority, fn -> FP004Lab.suppress(c.subject, c.owner) end, fn ->
                 save(c, c.input)
               end)
    end

    defp access(c, :read) do
      with {:ok, [event]} <- history(c), do: {:ok, event.id}
    end

    defp access(c, :retry) do
      with {:ok, event} <- save(c, c.input), do: {:ok, event.id}
    end

    test "aborting an outer transaction rolls back observation and replay identity", c do
      assert {:error, _} =
               Ash.transact(Authority, fn ->
                 assert {:ok, _} = save(c, c.input)
                 {:error, "forced synthetic rollback"}
               end)

      assert {:ok, []} = history(c)
      assert {:ok, accepted} = save(c, %{c.input | value: "synthetic-b"})
      assert {:ok, [only]} = history(c)
      assert accepted.id == only.id
    end

    test "an empty review cannot outlive an owner inventory change", c do
      assert {:ok, previous} = FP004Lab.review_empty(c.subject, c.owner)
      assert :ok = FP004Lab.invalidate_review(c.subject, c.owner)
      assert {:error, _} = FP004Lab.apply_empty(c.subject, c.owner, previous)
      assert :ok = FP004Lab.review(c.subject, c.owner)
      assert {:error, _} = FP004Lab.apply_empty(c.subject, c.owner, previous)
      assert {:ok, current} = FP004Lab.review_empty(c.subject, c.owner)
      refute previous == current
      assert :ok = FP004Lab.apply_empty(c.subject, c.owner, current)
      assert {:error, _} = save(c, c.input)
    end

    test "a first write invalidates the waiting empty-estate approval", c do
      assert {:ok, approval} = FP004Lab.review_empty(c.subject, c.owner)

      assert {{:ok, accepted}, {:error, _}} =
               OrderedRace.run(Authority, fn -> save(c, c.input) end, fn ->
                 FP004Lab.apply_empty(c.subject, c.owner, approval)
               end)

      assert {:error, _} = FP004Lab.review_empty(c.subject, c.owner)
      assert {:ok, [only]} = history(c)
      assert only.id == accepted.id
    end

    test "a committed empty-estate apply excludes a waiting first write", c do
      assert {:ok, approval} = FP004Lab.review_empty(c.subject, c.owner)

      assert {:ok, {:error, _}} =
               OrderedRace.run(
                 Authority,
                 fn -> FP004Lab.apply_empty(c.subject, c.owner, approval) end,
                 fn -> save(c, c.input) end
               )

      assert {:error, _} = history(c)
      assert {:error, _} = FP004Lab.review(c.subject, c.owner)
    end

    test "a writer dies after commit without replying and only exact retries recover the result",
         c do
      {pid, ref} =
        spawn_monitor(fn ->
          Sandbox.unboxed_run(Repo, fn ->
            {:ok, _} = save(c, c.input)
            exit(:reply_lost)
          end)
        end)

      assert_receive {:DOWN, ^ref, :process, ^pid, :reply_lost}, 5_000
      assert {:ok, [committed]} = history(c)
      assert {:error, _} = save(c, %{c.input | value: "synthetic-b"})
      assert {:ok, replay} = save(c, c.input)
      assert replay.id == committed.id and replay.known_at == committed.known_at
      assert {:ok, [_]} = history(c)
    end

    test "a fresh BEAM observes the conflict, stale review and suppression", c do
      other = FP004Lab.Fixture.subject()
      assert {:ok, first} = save(c, c.input)

      assert {:ok, second} =
               save(c, %{c.input | operation_id: Ecto.UUID.generate(), value: "synthetic-b"})

      stale = FP004Lab.Fixture.subject()
      assert {:ok, _} = save(stale, stale.input)
      assert :ok = FP004Lab.invalidate_review(stale.subject, stale.owner)
      assert {:ok, _} = save(other, other.input)
      assert :ok = FP004Lab.suppress(other.subject, other.owner)

      port =
        Port.open({:spawn_executable, System.find_executable("mise")}, [
          :binary,
          :exit_status,
          :stderr_to_stdout,
          args: [
            "exec",
            "--",
            "mix",
            "run",
            "--no-compile",
            "-e",
            "NewYou.FP004Lab.Restart.check()"
          ],
          env: [{~c"ERL_FLAGS", ~c"+S 2:2"}]
        ])

      payload = %{
        live: Map.take(c, [:subject, :credentials, :input]),
        suppressed: Map.take(other, [:subject, :credentials, :input]),
        stale: Map.take(stale, [:subject, :credentials, :input]),
        id: first.id,
        second: second.id
      }

      true = Port.command(port, Jason.encode!(payload) <> "\n")
      assert await_restart(port, false)
    end

    defp await_restart(port, observed) do
      receive do
        {^port, {:data, data}} ->
          await_restart(port, observed or String.contains?(data, "FP004_RESTART_OK"))

        {^port, {:exit_status, status}} ->
          status == 0 and observed
      after
        30_000 -> flunk("fresh BEAM did not exit")
      end
    end

    defp save(c, input), do: FP004Lab.write(c.subject, c.credentials, input)
    defp history(c), do: FP004Lab.history(c.subject, c.credentials)
  end
end
