if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.ExportOrderingTest do
    use ExUnit.Case, async: false
    alias Ecto.Adapters.SQL.Sandbox
    alias NewYou.{FP004Lab, Repo}
    import NewYou.FP004Lab.Fixture, only: [generation_status: 1, issued!: 1, release_status: 1]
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

    test "PostgreSQL rejects inconsistent export states", c do
      for fields <- [
            "state = 'unknown'",
            "state = 'ready'",
            "state = 'ready', capability_digest = 'x'",
            "projection_digest = NULL",
            "state = 'released', projection_digest = NULL",
            "state = 'revoked', capability_digest = credential_digest, projection_digest = NULL",
            "released_at = now()",
            "projection_digest = ''"
          ] do
        assert {:error,
                %Postgrex.Error{
                  postgres: %{code: :check_violation, constraint: "export_lifecycle"}
                }} =
                 Repo.query("UPDATE fp004_lab_exports SET #{fields} WHERE id = $1", [
                   Ecto.UUID.dump!(c.id)
                 ])
      end
    end

    for outcome <- [:released, :revoked] do
      test "failed #{outcome} update rolls back without returning data", c do
        token = issued!(generate(c))
        if unquote(outcome) == :revoked, do: age(c)
        before = stored(c)

        Repo.query!(
          "ALTER TABLE fp004_lab_exports ADD CONSTRAINT fail_transition CHECK (state <> '#{unquote(outcome)}') NOT VALID"
        )

        try do
          assert_unavailable(c, token)
          assert stored(c) == before
        after
          Repo.query!("ALTER TABLE fp004_lab_exports DROP CONSTRAINT fail_transition")
        end

        if unquote(outcome) == :revoked do
          assert {:error, :denied} = release(c, token)
          assert %{state: :revoked, projection_digest: nil, capability_digest: nil} = stored(c)
        else
          assert {:ok, 1} = release(c, token)
        end
      end
    end

    test "a deferred commit failure cannot expose the prepared projection", c do
      token = issued!(generate(c))
      before = stored(c)
      # An empty reference table lets the release UPDATE succeed, then fails COMMIT.
      Repo.query!("CREATE TABLE fp004_lab_no_states (state text PRIMARY KEY)")

      Repo.query!("""
      ALTER TABLE fp004_lab_exports ADD CONSTRAINT fail_commit
      FOREIGN KEY (state) REFERENCES fp004_lab_no_states(state)
      DEFERRABLE INITIALLY DEFERRED NOT VALID
      """)

      try do
        assert_unavailable(c, token)
        assert stored(c) == before
      after
        Repo.query!("ALTER TABLE fp004_lab_exports DROP CONSTRAINT fail_commit")
        Repo.query!("DROP TABLE fp004_lab_no_states")
      end

      assert {:ok, 1} = release(c, token)
    end

    test "an empty review cannot leave a live release token on retirement" do
      empty = FP004Lab.Fixture.subject()
      assert {:ok, approval} = FP004Lab.review_empty(empty.subject, empty.owner)
      assert {:ok, id} = request(empty)
      empty = Map.put(empty, :id, id)
      token = issued!(generate(empty))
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
      token = issued!(generate(c))

      age(c)
      assert {:error, :denied} = release(c, token)
      assert %{state: :revoked, capability_digest: nil, projection_digest: nil} = stored(c)
    end

    test "credential replacement cannot claim an older request even with fresh authority", c do
      assert {:ok, pending} = request(c)
      token = issued!(generate(c))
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
                 send(parent, {:temporary, extra, issued!(generate(c))})
                 {:error, :abort}
               end)

      assert_receive {:temporary, id, aborted}
      assert is_nil(Ash.get!(ExportRequest, id, authorize?: false, not_found_error?: false))
      assert %{state: :requested, capability_digest: nil} = stored(c)
      assert {:error, :denied} = release(c, aborted)
      replacement = issued!(generate(c))
      assert {:error, :denied} = release(c, aborted)
      assert {:ok, 1} = release(c, replacement)
    end

    test "unavailable authority and request reads fail closed without consuming the grant", c do
      token = issued!(generate(c))

      for table <- ["fp004_lab_authorities", "fp004_lab_exports"] do
        assert {:error, :unavailable} = blocked(table, fn -> release(c, token) end)
        assert %{state: :ready, released_at: nil} = stored(c)
      end

      assert {:ok, 1} = release(c, token)
    end

    test "missing and malformed subjects and request identifiers are denied", c do
      for subject <- [Ecto.UUID.generate(), "bad", nil] do
        assert {:error, :denied} = request(%{c | subject: subject})
      end

      for id <- [Ecto.UUID.generate(), "bad", nil] do
        assert {:error, :denied} = generation_status(generate(%{c | id: id}))
      end
    end

    test "a failed request insert returns unavailable and leaves no new request", c do
      Repo.query!(
        "ALTER TABLE fp004_lab_exports ADD CONSTRAINT fail_insert CHECK (state <> 'requested') NOT VALID"
      )

      try do
        assert {:error, :unavailable} = request(c)

        assert %{rows: [[1]]} =
                 Repo.query!("SELECT count(*) FROM fp004_lab_exports WHERE subject_id = $1", [
                   Ecto.UUID.dump!(c.subject)
                 ])
      after
        Repo.query!("ALTER TABLE fp004_lab_exports DROP CONSTRAINT fail_insert")
      end

      assert {:ok, _} = request(c)
    end

    test "a locked owner read fails as unavailable rather than producing an empty capability",
         c do
      for table <- ["fp004_lab_events", "fp004_lab_policies"] do
        assert {:error, :unavailable} = blocked(table, fn -> generation_status(generate(c)) end)
        assert %{state: :requested, capability_digest: nil} = stored(c)
      end

      token = issued!(generate(c))
      assert {:ok, 1} = release(c, token)
    end

    defp blocked(table, operation) do
      # Use a separate top-level transaction for the public failure boundary.
      {:ok, result} =
        Repo.transaction(fn ->
          Repo.query!("LOCK TABLE #{table} IN ACCESS EXCLUSIVE MODE")

          Task.async(fn -> run_with_lock_timeout(operation) end)
          |> Task.await(5000)
        end)

      result
    end

    defp run_with_lock_timeout(operation) do
      Sandbox.unboxed_run(Repo, fn ->
        Repo.query!("SET lock_timeout = '100ms'")

        try do
          operation.()
        after
          Repo.query!("RESET lock_timeout")
        end
      end)
    end

    for change <- [:withdrawal, :review, :deletion] do
      test "#{change} first denies both a waiting generation and a waiting release", c do
        for phase <- [:generate, :release] do
          subject = if phase == :generate, do: c, else: fresh()

          attempt =
            if phase == :generate do
              fn -> generation_status(generate(subject)) end
            else
              token = issued!(generate(subject))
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
        token = issued!(generation)
        assert %{state: :revoked, capability_digest: nil} = stored(c)
        assert {:error, :denied} = release(c, token)
      end

      test "a release committing before #{change} records only the earlier authorization", c do
        token = issued!(generate(c))

        assert {{:ok, 1}, :changed} =
                 OrderedRace.release_first(fn -> release(c, token) end, fn ->
                   change(c, unquote(change))
                 end)

        assert %{state: :released, capability_digest: nil, projection_digest: nil} = stored(c)
        assert {:error, :denied} = release(c, token)
      end
    end

    test "a release with a dropped reply cannot be redeemed by a waiting retry or fresh BEAM",
         c do
      token = issued!(generate(c))

      lost = fn ->
        assert {:ok, 1} = release(c, token)
        :reply_lost
      end

      assert {:reply_lost, {:error, :denied}} =
               OrderedRace.release_first(lost, fn -> release(c, token) end)

      committed = stored(c)
      assert committed.state == :released
      refute is_nil(committed.released_at)
      assert restart(c, token, :released) == :ok
      assert stored(c).released_at == committed.released_at
    end

    test "release uses one decision instant and rejects equality with expiry", c do
      token = issued!(generate(c))
      cutoff = stored(c).expires_at
      assert {:error, :denied} = release_at(c, token, cutoff)
      assert %{state: :revoked, released_at: nil, capability_digest: nil} = stored(c)

      other = fresh()
      token = issued!(generate(other))
      before = DateTime.add(stored(other).expires_at, -1, :microsecond)
      assert {:ok, 1} = release_at(other, token, before)
      assert %{state: :released, released_at: ^before} = stored(other)
    end

    defp release_at(c, token, instant) do
      release_status(
        FP004Lab.export_release(c.subject, c.owner, c.credentials, c.id, token, fn -> instant end)
      )
    end

    test "first use after restart revokes a dormant expired capability", c do
      token = issued!(generate(c))
      age(c)
      assert restart(c, token, :revoked) == :ok
      assert %{state: :revoked, capability_digest: nil, projection_digest: nil} = stored(c)
      assert {:error, :denied} = release(c, token)
    end

    test "failed assertion diagnostics omit capabilities and projection contents" do
      marker = "FP004_SECRET_" <> Ecto.UUID.generate()
      issued = {:ok, marker}
      released = {:ok, [%{value: marker}]}

      for check <- [
            fn -> issued!(issued) end,
            fn -> assert {:error, :denied} = generation_status(issued) end,
            fn -> FP004Lab.Fixture.assert_projection!(released, [%{value: "expected"}]) end,
            fn -> FP004Lab.Fixture.assert_projection!(released, []) end,
            fn -> assert {:error, :denied} = release_status(released) end
          ] do
        error = assert_raise ExUnit.AssertionError, check

        if String.contains?(Exception.format(:error, error, []), marker),
          do: flunk("protected value in assertion output")
      end
    end

    test "restart exceptions emit only a safe failure marker", c do
      assert restart(c, "FP004_SECRET_MARKER", :released, true) == :failed
    end

    defp restart(c, token, expected, malformed \\ false) do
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

      payload =
        if malformed, do: %{unexpected: token}, else: Map.put(payload, :expected, expected)

      true = Port.command(port, Jason.encode!(payload) <> "\n")
      restart_result(port, "", token)
    end

    defp restart_result(port, output, token) do
      receive do
        {^port, {:data, data}} ->
          restart_result(port, output <> data, token)

        {^port, {:exit_status, status}} ->
          cond do
            String.contains?(output, [token, "synthetic-a"]) -> flunk("sensitive restart output")
            status == 0 and String.contains?(output, "FP004_EXPORT_RESTART_OK") -> :ok
            status == 1 and String.contains?(output, "FP004_EXPORT_RESTART_FAILED") -> :failed
            true -> flunk("unexpected restart outcome")
          end
      after
        30_000 -> flunk("fresh BEAM did not exit")
      end
    end

    defp assert_unavailable(c, token) do
      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert {:error, :unavailable} = release(c, token)
        end)

      if String.contains?(log, [token, c.input.value]), do: flunk("sensitive failure log")
    end

    defp age(c) do
      Ash.update!(stored(c), %{expires_at: DateTime.add(DateTime.utc_now(), -1)},
        action: :age_fixture,
        authorize?: false
      )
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
      do: release_status(FP004Lab.export_release(c.subject, c.owner, c.credentials, c.id, token))

    defp stored(c), do: Ash.get!(ExportRequest, c.id, authorize?: false)
  end
end
