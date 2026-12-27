if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.FormReceiptTest do
    use ExUnit.Case, async: false
    alias Ecto.Adapters.SQL.Sandbox
    alias NewYou.{FP004Lab, Repo}
    alias NewYou.FP004Lab.{Authority, Event, FormReceipt, OrderedRace}
    alias NewYou.FP004Lab.IntakeBrowserDraft, as: Draft
    require Ash.Query

    setup_all do
      FP004Lab.Fixture.migrate()
    end

    setup do
      :ok = Sandbox.checkout(Repo, sandbox: false)
      c = FP004Lab.Fixture.subject()
      Map.merge(c, %{basis: basis(c), op: Ecto.UUID.generate()})
    end

    test "purpose replacement fences old receipts and a pending form", c do
      assert {:ok, %{id: parent} = original} = save(c)
      noop = %{c | basis: basis(c), op: Ecto.UUID.generate()}
      assert {:ok, {:unchanged, ^parent}} = save(noop)
      pending = %{c | basis: basis(c), op: Ecto.UUID.generate()}
      before = rows(c)

      assert :ok = FP004Lab.withdraw(c.subject, c.owner, c.credentials.purpose)
      purpose = Ecto.UUID.generate()
      assert :ok = FP004Lab.grant(c.subject, c.owner, purpose)
      credentials = %{c.credentials | purpose: purpose}

      assert {:error, :replay_mismatch} = save(%{c | credentials: credentials})
      assert {:error, :replay_mismatch} = save(%{noop | credentials: credentials})
      assert {:error, :invalid_lineage} = save(%{pending | credentials: credentials}, "present")
      assert before == rows(c)

      current = %{pending | credentials: credentials}
      current = %{current | basis: basis(current)}
      assert {:ok, child} = save(current, "present")
      assert %{parent_id: ^parent, kind: :correction, version: 2, value: "present"} = child
      assert {:ok, ^child} = save(current, "present")
      assert {[^original, ^child], receipts} = rows(c)
      assert length(receipts) == 3
    end

    test "wrong-session replay is denied without consuming the committed receipt", c do
      assert {:ok, event} = save(c)
      before = rows(c)
      wrong = %{c.credentials | session: Ecto.UUID.generate()}
      assert {:error, :denied} = save(%{c | credentials: wrong})
      assert {:ok, ^event} = save(c)
      assert before == rows(c)
    end

    test "receipt rejection rolls back the accepted assertion and releases the operation", c do
      # A sequence survives rollback and proves this connection saw the matching assertion.
      Repo.query!("CREATE TEMP SEQUENCE receipt_attempt")

      Repo.query!("""
      CREATE FUNCTION pg_temp.reject_receipt() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
        IF EXISTS (SELECT 1 FROM fp004_lab_events WHERE id = NEW.event_id
          AND subject_id = NEW.subject_id AND operation_id = NEW.operation_id) THEN
          PERFORM nextval('pg_temp.receipt_attempt');
          RAISE unique_violation USING CONSTRAINT = 'fp004_lab_form_receipts_subject_id_operation_id_index';
        END IF;
        RETURN NEW;
      END $$
      """)

      Repo.query!(
        "CREATE TRIGGER reject_receipt BEFORE INSERT ON fp004_lab_form_receipts FOR EACH ROW EXECUTE FUNCTION pg_temp.reject_receipt()"
      )

      try do
        assert {:error, :unavailable} = save(c)
        assert %{rows: [[true]]} = Repo.query!("SELECT is_called FROM receipt_attempt")
        assert {[], []} = rows(c)
      after
        Repo.query!("DROP TRIGGER reject_receipt ON fp004_lab_form_receipts")
      end

      assert {:ok, event} = save(c)
      assert {:ok, ^event} = save(c)
      assert_single(c, event)
    end

    test "equivalent submissions converge and changed retries cannot replace the winner", c do
      submit = fn -> save(c) end
      assert {{:ok, event}, {:ok, event}} = OrderedRace.run(Authority, submit, submit)
      assert_single(c, event)
      before = rows(c)
      assert {:error, :replay_mismatch} = save(c, "present")
      assert {:error, :replay_mismatch} = save(%{c | basis: basis(c)})
      assert {:error, :invalid_lineage} = save(%{c | op: Ecto.UUID.generate()})
      assert before == rows(c)
    end

    for identity <- [:same, :different] do
      test "competing saves with #{identity} operation identity", c do
        {other, reason} =
          case unquote(identity) do
            :same -> {c, :replay_mismatch}
            :different -> {%{c | op: Ecto.UUID.generate()}, :invalid_lineage}
          end

        assert {{:ok, event}, {:error, ^reason}} =
                 OrderedRace.run(Authority, fn -> save(c) end, fn -> save(other, "present") end)

        assert event.value == "negative"
        assert_single(c, event)
      end
    end

    for first <- [:noop, :correction] do
      test "#{first} commits first when both edits use the same parent", c do
        assert {:ok, %{id: parent} = original} = save(c)
        noop = %{c | basis: basis(c), op: Ecto.UUID.generate()}
        edit = %{noop | op: Ecto.UUID.generate()}
        unchanged = fn -> save(noop) end
        correct = fn -> save(edit, "present") end

        {child, count} =
          case unquote(first) do
            :noop ->
              assert {{:ok, {:unchanged, ^parent}}, {:ok, child}} =
                       OrderedRace.run(Authority, unchanged, correct)

              assert {:ok, {:unchanged, ^parent}} = unchanged.()
              {child, 3}

            :correction ->
              assert {{:ok, child}, {:error, :invalid_lineage}} =
                       OrderedRace.run(Authority, correct, unchanged)

              {child, 2}
          end

        assert %{parent_id: ^parent, kind: :correction, version: 2, value: "present"} = child
        assert {[^original, ^child], receipts} = rows(c)
        assert length(receipts) == count

        assert Enum.any?(
                 receipts,
                 &(&1.operation_id == edit.op and &1.event_id == child.id and not &1.unchanged)
               )

        assert Enum.any?(
                 receipts,
                 &(&1.operation_id == noop.op and &1.event_id == parent and &1.unchanged)
               ) == (count == 3)
      end
    end

    test "a fresh BEAM reauthorizes the lost reply and replays the committed event", c do
      {pid, ref} =
        spawn_monitor(fn ->
          Sandbox.unboxed_run(Repo, fn ->
            {:ok, _} = save(c)
          end)

          exit(:reply_lost)
        end)

      assert_receive {:DOWN, ^ref, :process, ^pid, :reply_lost}, 5000
      assert {[event], [_]} = before = rows(c)
      assert_single(c, event)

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
            "NewYou.FP004Lab.Restart.form()"
          ],
          env: [{~c"ERL_FLAGS", ~c"+S 2:2"}]
        ])

      payload = Map.take(c, [:subject, :credentials, :op, :basis]) |> Map.put(:id, event.id)
      true = Port.command(port, Jason.encode!(payload) <> "\n")
      assert_receive {^port, {:exit_status, 0}}, 30_000
      assert before == rows(c)
    end

    for mode <- [:restricted, :remove] do
      test "#{mode} disposition prevents replay and reuse of both receipt identities", c do
        assert {:ok, %{id: id}} = save(c)
        noop = %{c | basis: basis(c), op: Ecto.UUID.generate()}
        assert {:ok, {:unchanged, ^id}} = save(noop)
        mode = unquote(mode)
        purpose = restriction_purpose(mode)

        assert {:ok, 1} =
                 FP004Lab.set_policy(c.subject, c.owner, id, mode, :fixture_basis, purpose, 0)

        assert_before_disposition(mode, c, noop, id)
        assert :ok = FP004Lab.dispose(c.subject, c.owner, id, 1)
        assert_hidden(c, noop)
      end
    end

    defp assert_before_disposition(:restricted, c, noop, _id), do: assert_hidden(c, noop)

    defp assert_before_disposition(:remove, c, noop, id) do
      assert {:ok, %{id: ^id}} = save(c)
      assert {:ok, {:unchanged, ^id}} = save(noop)
    end

    defp restriction_purpose(:restricted), do: Ecto.UUID.generate()
    defp restriction_purpose(:remove), do: nil

    defp assert_hidden(c, noop) do
      assert {:ok, []} = FP004Lab.history(c.subject, c.credentials)
      assert {[_], [_, _]} = before = rows(c)

      for request <- [c, noop] do
        assert {:error, :replay_mismatch} = save(request)
        assert {:error, :replay_mismatch} = save(%{request | basis: basis(c)}, "present")

        input = Map.merge(c.input, %{operation_id: request.op, field: :weight, value: "negative"})
        reason = if request.op == c.op, do: :denied, else: :replay_mismatch
        assert {:error, ^reason} = FP004Lab.save_intake(c.subject, c.credentials, input)

        assert {:error, :denied} =
                 FP004Lab.write(c.subject, c.credentials, %{c.input | operation_id: request.op})
      end

      assert before == rows(c)
    end

    defp basis(c) do
      {:ok, snapshot} = Draft.read(c.subject, c.credentials)
      snapshot.form_basis
    end

    defp save(c, value \\ "negative"),
      do: Draft.save(c.subject, c.credentials, c.op, value, c.basis)

    defp rows(c) do
      events =
        Event
        |> Ash.Query.filter(subject_id == ^c.subject)
        |> Ash.Query.sort(:version)
        |> Ash.read!(authorize?: false)

      receipts =
        FormReceipt
        |> Ash.Query.filter(subject_id == ^c.subject)
        |> Ash.Query.sort(:operation_id)
        |> Ash.read!(authorize?: false)

      {events, receipts}
    end

    defp assert_single(c, event) do
      assert %{version: 1, parent_id: nil, id: id, operation_id: op} = event
      assert op == c.op
      assert {[^event], [%{event_id: ^id, operation_id: ^op, unchanged: false}]} = rows(c)
    end
  end
end
