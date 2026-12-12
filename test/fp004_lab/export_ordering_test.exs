if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.ExportOrderingTest do
    use ExUnit.Case, async: false
    alias Ecto.Adapters.SQL.Sandbox
    alias NewYou.{FP004Lab, Repo}
    import NewYou.FP004Lab.Fixture, only: [generation_status: 1]
    alias NewYou.FP004Lab.{Authority, ExportRequest, OrderedRace}

    setup_all do
      FP004Lab.Fixture.migrate()
    end

    setup do
      :ok = Sandbox.checkout(Repo, sandbox: false)
      c = FP004Lab.Fixture.subject()
      assert {:ok, _} = FP004Lab.write(c.subject, c.credentials, c.input)
      assert {:ok, id} = request(c)
      Map.put(c, :id, id)
    end

    test "an empty review cannot leave a live release token on retirement" do
      empty = FP004Lab.Fixture.subject()
      assert {:ok, approval} = FP004Lab.review_empty(empty.subject, empty.owner)
      assert {:ok, id} = request(empty)
      empty = Map.put(empty, :id, id)
      assert {:ok, token} = generate(empty)
      assert :ok = FP004Lab.apply_empty(empty.subject, empty.owner, approval)
      assert %{state: :revoked, capability_digest: nil} = stored(empty)
      assert {:error, :denied} = release(empty, token)
    end

    test "a new eligible version cannot silently expand a queued request", c do
      assert {:ok, _} =
               FP004Lab.write(c.subject, c.credentials, %{
                 c.input
                 | operation_id: Ecto.UUID.generate()
               })

      assert {:error, :denied} = generation_status(generate(c))
      assert %{state: :revoked, projection_digest: nil} = stored(c)
    end

    test "an expired capability is terminal and stripped of its digests", c do
      assert {:ok, token} = generate(c)

      Ash.update!(stored(c), %{expires_at: DateTime.add(DateTime.utc_now(), -1)},
        action: :age_fixture,
        authorize?: false
      )

      assert {:error, :denied} = release(c, token)
      assert %{state: :revoked, capability_digest: nil, projection_digest: nil} = stored(c)
    end

    test "credential replacement cannot claim an older request even with fresh authority", c do
      assert {:ok, pending} = request(c)
      assert {:ok, token} = generate(c)
      assert {:ok, session} = FP004Lab.rotate(c.subject, c.owner, :session)
      current = %{c | credentials: %{c.credentials | session: session}}
      assert {:error, :denied} = generation_status(generate(%{current | id: pending}))
      assert {:error, :denied} = release(current, token)
      assert {:ok, _} = request(current)
    end

    test "a rollback cannot consume a grant or commit a pending request", c do
      parent = self()

      assert {:error, _} =
               Ash.transact(Authority, fn ->
                 assert {:ok, extra} = request(c)
                 send(parent, {:temporary, extra})
                 assert {:ok, _} = generate(c)
                 {:error, :abort}
               end)

      assert_receive {:temporary, id}
      assert is_nil(Ash.get!(ExportRequest, id, authorize?: false, not_found_error?: false))
      assert %{state: :requested, capability_digest: nil} = stored(c)
      assert {:ok, _} = generate(c)
    end

    test "a locked owner read fails as unavailable rather than producing an empty capability",
         c do
      # The reader needs its own top-level transaction so the public
      # boundary, not an enclosing transaction, classifies the failed read.
      assert {:ok, result} =
               Repo.transaction(fn ->
                 Repo.query!("LOCK TABLE fp004_lab_events IN ACCESS EXCLUSIVE MODE")

                 Task.async(fn ->
                   Sandbox.unboxed_run(Repo, fn ->
                     Repo.query!("SET lock_timeout = '100ms'")

                     try do
                       generation_status(generate(c))
                     after
                       Repo.query!("RESET lock_timeout")
                     end
                   end)
                 end)
                 |> Task.await(5000)
               end)

      assert {:error, :unavailable} = result
      assert %{state: :requested, capability_digest: nil} = stored(c)
      assert {:ok, token} = generate(c)
      assert {:ok, [_]} = release(c, token)
    end

    for change <- [:withdrawal, :review, :deletion] do
      test "#{change} first denies both a waiting generation and a waiting release", c do
        for phase <- [:generate, :release] do
          subject = if phase == :generate, do: c, else: fresh()

          attempt =
            if phase == :generate do
              fn -> generation_status(generate(subject)) end
            else
              {:ok, token} = generate(subject)
              fn -> release(subject, token) end
            end

          assert {:changed, {:error, :denied}} =
                   OrderedRace.run(Authority, fn -> change(subject, unquote(change)) end, attempt)

          refute stored(subject).released_at
        end
      end
    end

    for change <- [:withdrawal, :review, :deletion] do
      test "a generation ahead of #{change} leaves no usable capability", c do
        {generation, change_result} =
          OrderedRace.run(Authority, fn -> generate(c) end, fn ->
            change(c, unquote(change))
          end)

        assert :issued = generation_status(generation)
        assert :changed = change_result
        {:ok, token} = generation
        assert %{state: :revoked, capability_digest: nil} = stored(c)
        assert {:error, :denied} = release(c, token)
      end

      test "a release committing before #{change} records only the earlier authorization", c do
        assert {:ok, token} = generate(c)

        assert {{:ok, [_]}, :changed} =
                 OrderedRace.release_first(fn -> release(c, token) end, fn ->
                   change(c, unquote(change))
                 end)

        assert %{state: :released, capability_digest: nil, projection_digest: nil} = stored(c)
        assert {:error, :denied} = release(c, token)
      end
    end

    test "a release with a dropped reply cannot be redeemed by a waiting retry or fresh BEAM",
         c do
      assert {:ok, token} = generate(c)

      lost = fn ->
        assert {:ok, [_]} = release(c, token)
        :reply_lost
      end

      assert {:reply_lost, {:error, :denied}} =
               OrderedRace.release_first(lost, fn -> release(c, token) end)

      committed = stored(c)
      assert committed.state == :released
      refute is_nil(committed.released_at)
      # A private pipe keeps the synthetic capability out of argv and logs.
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
            "NewYou.FP004Lab.Restart.check_export()"
          ],
          env: [{~c"ERL_FLAGS", ~c"+S 2:2"}]
        ])

      payload = c |> Map.take([:subject, :owner, :id, :credentials]) |> Map.put(:token, token)
      true = Port.command(port, Jason.encode!(payload) <> "\n")
      assert restarted?(port, false)
      assert stored(c).released_at == committed.released_at
    end

    defp restarted?(port, seen) do
      receive do
        {^port, {:data, data}} ->
          restarted?(port, seen or String.contains?(data, "FP004_EXPORT_RESTART_OK"))

        {^port, {:exit_status, status}} ->
          status == 0 and seen
      after
        30_000 -> flunk("fresh BEAM did not exit")
      end
    end

    defp fresh do
      c = FP004Lab.Fixture.subject()
      {:ok, _} = FP004Lab.write(c.subject, c.credentials, c.input)
      {:ok, id} = request(c)
      Map.put(c, :id, id)
    end

    defp change(c, :withdrawal) do
      assert :ok = FP004Lab.withdraw(c.subject, c.owner, c.credentials.purpose)
      :changed
    end

    defp change(c, :review) do
      assert :ok = FP004Lab.invalidate_review(c.subject, c.owner)
      :changed
    end

    defp change(c, :deletion) do
      assert {:ok, _} = FP004Lab.request_deletion(c.subject, c.owner, Ecto.UUID.generate(), true)
      :changed
    end

    defp request(c),
      do:
        FP004Lab.export_request(
          c.subject,
          c.owner,
          c.credentials,
          DateTime.add(DateTime.utc_now(), 600)
        )

    defp generate(c), do: FP004Lab.export_generate(c.subject, c.owner, c.credentials, c.id)

    defp release(c, token),
      do: FP004Lab.export_release(c.subject, c.owner, c.credentials, c.id, token)

    defp stored(c), do: Ash.get!(ExportRequest, c.id, authorize?: false)
  end
end
