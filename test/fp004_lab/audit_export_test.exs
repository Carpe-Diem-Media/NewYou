if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.AuditExportTest do
    use ExUnit.Case, async: false
    alias Ecto.Adapters.SQL.Sandbox
    alias NewYou.{FP004Lab, Repo}
    alias NewYou.FP004Lab.ExportAudit

    setup_all do
      :ok = FP004Lab.Fixture.migrate()
      Sandbox.mode(Repo, :auto)
      on_exit(fn -> Sandbox.mode(Repo, :manual) end)
      :ok
    end

    defp ready do
      c = FP004Lab.Fixture.subject()
      {:ok, _} = FP004Lab.write(c.subject, c.credentials, c.input)

      {:ok, id} =
        FP004Lab.export_request(
          c.subject,
          c.owner,
          c.credentials,
          DateTime.add(DateTime.utc_now(), 60)
        )

      token =
        FP004Lab.Fixture.issued!(FP004Lab.export_generate(c.subject, c.owner, c.credentials, id))

      {c, id, token}
    end

    defp observe({c, id, token}, mode, hooks) do
      FP004Lab.export_observe(c.subject, c.owner, c.credentials, id, token, mode, hooks)
    end

    defp admission(id), do: Ash.get!(FP004Lab.ExportAdmission, id, authorize?: false)
    defp request(id), do: Ash.get!(FP004Lab.ExportRequest, id, authorize?: false)

    test "withdrawal commits after consumption but before the first byte" do
      {c, id, _} = input = ready()

      stop = fn attempt ->
        send(self(), {:released, attempt})

        Task.async(fn ->
          assert request(id).state == :released
          FP004Lab.withdraw(c.subject, c.owner, c.credentials.purpose)
        end)
        |> Task.await()
      end

      result = observe(input, :complete, after_release: stop)
      assert_received {:released, attempt}
      refute_received {:synthetic_handoff, ^attempt, _}
      assert result == {:error, :denied}
      assert admission(attempt).phase == :handoff_denied
      assert request(id).state == :released
      assert {:ok, nil} = ExportAudit.observation(attempt)
    end

    test "a changed projection cannot be substituted after release" do
      {c, id, _} = input = ready()

      change = fn attempt ->
        assert admission(attempt).phase == :released
        assert {:error, :mismatch} = FP004Lab.recover_unknown(attempt)

        {:ok, _} =
          FP004Lab.write(c.subject, c.credentials, %{c.input | operation_id: Ecto.UUID.generate()})

        :ok
      end

      assert {:error, :denied} = observe(input, :complete, after_release: change)
      assert request(id).state == :released
      refute_received {:synthetic_handoff, _, _}
    end

    test "zero bytes consumes the request and cannot be replayed" do
      {_, id, _} = input = ready()
      assert {:ok, attempt} = observe(input, :none, [])
      assert {:ok, %{outcome: :none}} = ExportAudit.observation(attempt)
      assert request(id).state == :released
      assert {:error, :denied} = observe(input, :complete, [])
      refute_received {:synthetic_handoff, _, _}
    end

    test "recovery cannot take over a live observer" do
      check = fn attempt ->
        result = Task.async(fn -> FP004Lab.recover_unknown(attempt) end) |> Task.await()
        assert {:error, :mismatch} = result
        assert {:error, :mismatch} = FP004Lab.recover_unknown(attempt)
        assert {:ok, nil} = ExportAudit.observation(attempt)
        :ok
      end

      assert {:ok, attempt} = observe(ready(), :partial, after_handoff: check)
      assert {:ok, %{outcome: :partial}} = ExportAudit.observation(attempt)
    end

    test "an admitted attempt cannot claim a different request or projection" do
      {c, id, _} = input = ready()

      {:ok, other} =
        FP004Lab.export_request(
          c.subject,
          c.owner,
          c.credentials,
          DateTime.add(DateTime.utc_now(), 60)
        )

      check = fn attempt ->
        a = admission(attempt)
        r = request(id)
        assert a.phase == :admitted

        purpose = c.credentials.purpose
        digest = r.projection_digest
        assert a.binding == ExportAudit.binding(r, c.owner, purpose, digest)

        for changed <- [
              %{r | id: other},
              %{r | subject_id: Ecto.UUID.generate()},
              %{r | generation: r.generation + 1}
            ] do
          refute a.binding == ExportAudit.binding(changed, c.owner, purpose, digest)
        end

        refute a.binding == ExportAudit.binding(r, Ecto.UUID.generate(), purpose, digest)
        refute a.binding == ExportAudit.binding(r, c.owner, Ecto.UUID.generate(), digest)
        refute a.binding == ExportAudit.binding(r, c.owner, purpose, <<0::256>>)
        assert {:error, :mismatch} = FP004Lab.recover_unknown(attempt)
        :ok
      end

      assert {:ok, _} = observe(input, :complete, after_admission: check)
    end

    test "only the matching late sink report resolves unknown, without another handoff" do
      interrupted = fn attempt ->
        send(self(), {:stopped, attempt})
        raise "lost observation"
      end

      for mode <- [:partial, :complete] do
        assert_raise RuntimeError, "lost observation", fn ->
          observe(ready(), mode, after_handoff: interrupted)
        end
      end

      assert_received {:stopped, first}
      assert_received {:stopped, second}
      assert_received {:sink_evidence, ^first, proof}
      assert_received {:sink_evidence, ^second, unrelated}
      assert_received {:synthetic_handoff, ^first, _}
      assert admission(first).phase == :pending
      assert {:ok, %{outcome: :unknown} = history} = FP004Lab.recover_unknown(first)
      assert {:error, :mismatch} = ExportAudit.reconcile(first, unrelated)
      assert {:error, :mismatch} = ExportAudit.reconcile(first, :complete)

      assert {:ok, %{outcome: :partial} = resolution} =
               ExportAudit.reconcile(first, proof)

      assert {:ok, ^resolution} = ExportAudit.reconcile(first, proof)
      assert {:error, :mismatch} = ExportAudit.reconcile(first, unrelated)
      assert {:ok, ^history} = ExportAudit.observation(first)
      assert admission(first).phase == :reconciled
      refute_received {:synthetic_handoff, ^first, _}
    end

    test "partial handoff holds authority until the sink returns" do
      {c, _, _} = input = ready()

      first = fn barrier ->
        {:ok, attempt} = observe(input, :partial, after_handoff: barrier)
        assert_received {:synthetic_handoff, ^attempt, _}
        refute_received {:synthetic_handoff, ^attempt, _}
        attempt
      end

      {attempt, :ok} =
        FP004Lab.OrderedRace.handoff_first(first, fn ->
          FP004Lab.withdraw(c.subject, c.owner, c.credentials.purpose)
        end)

      assert {:ok, %{outcome: :partial}} = ExportAudit.observation(attempt)
    end

    test "four distinct synthetic handoffs preserve their actual observations" do
      c = FP004Lab.Fixture.subject()
      {:ok, _} = FP004Lab.write(c.subject, c.credentials, c.input)

      {:ok, _} =
        FP004Lab.write(c.subject, c.credentials, %{c.input | operation_id: Ecto.UUID.generate()})

      attempts =
        for expected <- [:none, :partial, :complete, :unknown] do
          {:ok, request} =
            FP004Lab.export_request(
              c.subject,
              c.owner,
              c.credentials,
              DateTime.add(DateTime.utc_now(), 60)
            )

          {:ok, token} = FP004Lab.export_generate(c.subject, c.owner, c.credentials, request)

          assert {:ok, attempt} =
                   FP004Lab.export_observe(
                     c.subject,
                     c.owner,
                     c.credentials,
                     request,
                     token,
                     expected
                   )

          assert {:ok, record} = ExportAudit.observation(attempt)
          assert record.outcome == expected

          assert %{request_id: ^request} =
                   Ash.get!(FP004Lab.ExportAdmission, attempt, authorize?: false)

          assert record.admission_id == attempt

          case expected do
            :none ->
              refute_received {:synthetic_handoff, ^attempt, _}
              refute_received {:sink_report, ^attempt, _}

            :partial ->
              assert_received {:synthetic_handoff, ^attempt, first}
              assert first > 0
              refute_received {:synthetic_handoff, ^attempt, _}
              assert_received {:sink_report, ^attempt, ^first}

            :complete ->
              assert_received {:synthetic_handoff, ^attempt, first}
              assert_received {:synthetic_handoff, ^attempt, second}
              assert_received {:sink_report, ^attempt, observed}
              assert first > 0 and second > 0 and observed == first + second

            :unknown ->
              assert_received {:synthetic_handoff, ^attempt, _}
              assert_received {:synthetic_handoff, ^attempt, _}
              refute_received {:sink_report, ^attempt, _}
          end

          assert {:ok, same} = ExportAudit.record(attempt, expected)
          assert same.id == record.id
          changed = if expected == :complete, do: :none, else: :complete
          assert {:error, :mismatch} = ExportAudit.record(attempt, changed)
          attempt
        end

      assert length(Enum.uniq(attempts)) == 4
    end

    test "admission is committed independently and current authority is checked again" do
      c = FP004Lab.Fixture.subject()

      {:ok, request} =
        FP004Lab.export_request(
          c.subject,
          c.owner,
          c.credentials,
          DateTime.add(DateTime.utc_now(), 60)
        )

      {:ok, token} = FP004Lab.export_generate(c.subject, c.owner, c.credentials, request)

      callback = fn attempt ->
        send(self(), {:admission, attempt})

        assert {:ok, %FP004Lab.ExportAdmission{request_id: ^request}} =
                 Task.async(fn ->
                   Ash.get(FP004Lab.ExportAdmission, attempt, authorize?: false)
                 end)
                 |> Task.await()

        assert {:error, :mismatch} = ExportAudit.record(attempt, :complete)
        assert {:ok, nil} = ExportAudit.observation(attempt)
        assert :ok = FP004Lab.invalidate_review(c.subject, c.owner)
        :ok
      end

      assert {:error, :denied} =
               FP004Lab.export_observe(
                 c.subject,
                 c.owner,
                 c.credentials,
                 request,
                 token,
                 :complete,
                 after_admission: callback
               )

      assert_received {:admission, attempt}
      assert admission(attempt).phase == :release_denied
      assert request(request).state == :revoked
      assert {:ok, nil} = ExportAudit.observation(attempt)
      refute_received {:synthetic_handoff, _, _}
    end

    test "an interrupted observer can record unknown without repeating release" do
      c = FP004Lab.Fixture.subject()

      {:ok, request} =
        FP004Lab.export_request(
          c.subject,
          c.owner,
          c.credentials,
          DateTime.add(DateTime.utc_now(), 60)
        )

      {:ok, token} = FP004Lab.export_generate(c.subject, c.owner, c.credentials, request)

      callback = fn attempt ->
        send(self(), {:admitted, attempt})
        raise "observer stopped"
      end

      assert_raise RuntimeError, "observer stopped", fn ->
        FP004Lab.export_observe(
          c.subject,
          c.owner,
          c.credentials,
          request,
          token,
          :complete,
          after_handoff: callback
        )
      end

      assert_received {:admitted, attempt}
      assert {:ok, %{outcome: :unknown}} = FP004Lab.recover_unknown(attempt)
      assert {:ok, %{outcome: :unknown}} = FP004Lab.recover_unknown(attempt)
      assert_received {:synthetic_handoff, ^attempt, _}
      assert_received {:synthetic_handoff, ^attempt, _}

      assert {:error, :denied} =
               FP004Lab.export_release(c.subject, c.owner, c.credentials, request, token)
    end

    test "unavailable admission storage prevents release and preserves the unspent request" do
      c = FP004Lab.Fixture.subject()
      {:ok, _} = FP004Lab.write(c.subject, c.credentials, c.input)

      {:ok, id} =
        FP004Lab.export_request(
          c.subject,
          c.owner,
          c.credentials,
          DateTime.add(DateTime.utc_now(), 60)
        )

      {:ok, token} = FP004Lab.export_generate(c.subject, c.owner, c.credentials, id)
      parent = self()

      assert {:ok, {:error, :unavailable}} =
               Repo.transaction(fn ->
                 Repo.query!("LOCK TABLE fp004_export_admissions IN ACCESS EXCLUSIVE MODE")

                 Task.async(fn ->
                   Sandbox.unboxed_run(Repo, fn ->
                     Repo.query!("SET lock_timeout = '100ms'")

                     try do
                       FP004Lab.export_observe(
                         c.subject,
                         c.owner,
                         c.credentials,
                         id,
                         token,
                         :complete,
                         after_admission: fn _ ->
                           send(parent, :admitted)
                           :ok
                         end
                       )
                     after
                       Repo.query!("RESET lock_timeout")
                     end
                   end)
                 end)
                 |> Task.await()
               end)

      refute_received :admitted
      assert %{state: :ready} = Ash.get!(FP004Lab.ExportRequest, id, authorize?: false)
      assert {:ok, [_]} = FP004Lab.export_release(c.subject, c.owner, c.credentials, id, token)
    end

    test "denied admission never hands off" do
      c = FP004Lab.Fixture.subject()

      {:ok, request} =
        FP004Lab.export_request(
          c.subject,
          c.owner,
          c.credentials,
          DateTime.add(DateTime.utc_now(), 60)
        )

      {:ok, _token} = FP004Lab.export_generate(c.subject, c.owner, c.credentials, request)

      assert {:error, :denied} =
               FP004Lab.export_observe(
                 c.subject,
                 c.owner,
                 c.credentials,
                 request,
                 "bad",
                 :complete
               )

      refute_received {:synthetic_handoff, _, _}
    end
  end
end
