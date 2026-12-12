if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.AuditExportTest do
    use ExUnit.Case, async: false
    alias Ecto.Adapters.SQL.Sandbox
    alias NewYou.{FP004Lab, Repo}

    setup_all do
      :ok = FP004Lab.Fixture.migrate()
      Sandbox.mode(Repo, :auto)
      on_exit(fn -> Sandbox.mode(Repo, :manual) end)
      :ok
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

          assert {:ok, record} = FP004Lab.ExportAudit.observation(attempt)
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

          assert {:ok, same} = FP004Lab.ExportAudit.record(attempt, expected)
          assert same.id == record.id
          changed = if expected == :complete, do: :none, else: :complete
          assert {:error, :mismatch} = FP004Lab.ExportAudit.record(attempt, changed)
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
        assert {:ok, %FP004Lab.ExportAdmission{request_id: ^request}} =
                 Task.async(fn ->
                   Ash.get(FP004Lab.ExportAdmission, attempt, authorize?: false)
                 end)
                 |> Task.await()

        assert {:error, :mismatch} = FP004Lab.ExportAudit.record(attempt, :complete)
        assert {:ok, nil} = FP004Lab.ExportAudit.observation(attempt)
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
