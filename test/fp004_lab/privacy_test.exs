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

    test "withdrawal accepts the original grant spelling and records the canonical UUID", c do
      original = "ABCDEF01-2345-4678-9ABC-DEF012345678"
      canonical = String.downcase(original)
      previous = c.credentials.purpose
      assert :ok = FP004Lab.withdraw(c.subject, c.owner, previous)
      assert :ok = FP004Lab.grant(c.subject, c.owner, original)
      assert {:error, :denied} = FP004Lab.withdraw(c.subject, Ecto.UUID.generate(), original)
      assert {:error, :denied} = FP004Lab.withdraw(c.subject, c.owner, previous)
      assert :ok = FP004Lab.withdraw(c.subject, c.owner, original)
      assert {:error, :denied} = FP004Lab.withdraw(c.subject, c.owner, canonical)
      assert {:error, :denied} = FP004Lab.grant(c.subject, c.owner, original)

      row = authority(c)
      refute row.purpose_active
      assert row.purpose_id == canonical
      assert row.used_purposes == [canonical, previous]
    end

    test "rotation rejects current and historical purposes even in uppercase", c do
      old = c.credentials.purpose
      assert {:ok, fresh} = FP004Lab.rotate(c.subject, c.owner, :purpose)

      for collision <- [old, fresh] do
        assert {:error, :denied} =
                 FP004Lab.rotate(c.subject, c.owner, :purpose, String.upcase(collision))
      end

      assert {:ok, []} = FP004Lab.history(c.subject, %{c.credentials | purpose: fresh})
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
      assert :ok = FP004Lab.close(c.subject, c.owner, c.credentials.session)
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
      assert :ok = FP004Lab.close(c.subject, c.owner, c.credentials.session)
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
      assert :ok = FP004Lab.close(c.subject, c.owner, c.credentials.session)
      assert {:error, :denied} = FP004Lab.history(c.subject, c.credentials)
      assert {:ok, receipt} = FP004Lab.recovery_receipt(c.subject, c.owner, true)
      assert {:ok, session} = FP004Lab.recover(c.subject, c.owner, receipt)
      assert {:error, :denied} = FP004Lab.history(c.subject, c.credentials)
      assert {:ok, [_]} = FP004Lab.history(c.subject, %{c.credentials | session: session})
      assert :ok = FP004Lab.close(c.subject, c.owner, session)
      assert {:ok, pending} = FP004Lab.recovery_receipt(c.subject, c.owner, true)
      authority = authority(c)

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

    test "delayed closure cannot close a recovered session", c do
      close = fn -> FP004Lab.close(c.subject, c.owner, c.credentials.session) end
      assert :ok = close.()
      assert {:ok, receipt} = FP004Lab.recovery_receipt(c.subject, c.owner, true)
      assert {:error, :denied} = close.()
      assert {:ok, session} = FP004Lab.recover(c.subject, c.owner, receipt)

      assert {:error, :denied} = close.()
      assert {:ok, []} = FP004Lab.history(c.subject, %{c.credentials | session: session})
      assert :ok = FP004Lab.close(c.subject, c.owner, session)
      assert {:error, :denied} = FP004Lab.history(c.subject, %{c.credentials | session: session})
      assert {:error, :denied} = FP004Lab.recover(c.subject, c.owner, receipt)
    end

    test "suppression prevents recovery", c do
      assert :ok = FP004Lab.close(c.subject, c.owner, c.credentials.session)
      assert {:ok, receipt} = FP004Lab.recovery_receipt(c.subject, c.owner, true)
      assert :ok = FP004Lab.suppress(c.subject, c.owner)
      assert {:error, :denied} = FP004Lab.recover(c.subject, c.owner, receipt)
    end

    test "only the latest receipt on this owner's closed subject can rotate the session", c do
      other = Ecto.UUID.generate()
      other_session = Ecto.UUID.generate()

      :ok =
        FP004Lab.register(
          other,
          other_session,
          c.credentials.right,
          c.credentials.purpose,
          c.owner
        )

      :ok = FP004Lab.close(other, c.owner, other_session)
      {:ok, foreign} = FP004Lab.recovery_receipt(other, c.owner, true)
      first = close_with_receipt(c)
      {:ok, latest} = FP004Lab.recovery_receipt(c.subject, c.owner, true)
      assert {:error, :denied} = FP004Lab.recover(other, c.owner, latest)
      assert {:error, :denied} = FP004Lab.recover(c.subject, c.owner, foreign)
      assert {:error, :denied} = FP004Lab.recover(c.subject, c.owner, first)
      assert {:error, :denied} = FP004Lab.recover(c.subject, Ecto.UUID.generate(), latest)
      assert authority(c).session_id == c.credentials.session
      assert {:ok, session} = FP004Lab.recover(c.subject, c.owner, latest)
      assert {:error, :denied} = FP004Lab.recover(c.subject, c.owner, latest)
      assert authority(c).session_id == session
      assert {:ok, _} = FP004Lab.recover(other, c.owner, foreign)
    end

    test "a fresh BEAM consumes only the live receipt and cannot reopen a suppressed subject" do
      Sandbox.unboxed_run(Repo, fn ->
        live = FP004Lab.Fixture.subject()
        blocked = FP004Lab.Fixture.subject()
        assert {:ok, first} = FP004Lab.write(live.subject, live.credentials, live.input)
        assert :ok = FP004Lab.withdraw(live.subject, live.owner, live.credentials.purpose)
        stale = close_with_receipt(live)
        assert {:ok, latest} = FP004Lab.recovery_receipt(live.subject, live.owner, true)
        denied = close_with_receipt(blocked)
        assert :ok = FP004Lab.suppress(blocked.subject, blocked.owner)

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
              "NewYou.FP004Lab.Restart.recovery()"
            ],
            env: [{~c"ERL_FLAGS", ~c"+S 2:2"}]
          ])

        payload = [
          live.subject,
          live.owner,
          stale,
          latest,
          blocked.subject,
          blocked.owner,
          denied
        ]

        true = Port.command(port, Jason.encode!(payload) <> "\n")
        assert_receive {^port, {:exit_status, 0}}, 30_000

        row = authority(live)
        assert is_nil(row.closed_at) and is_nil(row.recovery_receipt)
        refute row.session_id == live.credentials.session
        assert row.right_id == live.credentials.right
        refute row.purpose_active
        assert {:error, :denied} = FP004Lab.recover(live.subject, live.owner, latest)

        assert {:error, :denied} =
                 FP004Lab.history(live.subject, %{live.credentials | session: row.session_id})

        purpose = Ash.UUID.generate()
        assert :ok = FP004Lab.grant(live.subject, live.owner, purpose)
        current = %{live.credentials | session: row.session_id, purpose: purpose}
        assert {:ok, [^first]} = FP004Lab.history(live.subject, current)
        suppressed = authority(blocked)
        assert suppressed.suppressed and not is_nil(suppressed.closed_at)
        assert suppressed.session_id == blocked.credentials.session

        assert {:error, :denied} =
                 FP004Lab.progress(blocked.subject, blocked.credentials, :standard)
      end)
    end

    test "one competing consumer commits even when its acknowledgement is lost" do
      Sandbox.unboxed_run(Repo, fn ->
        c = FP004Lab.Fixture.subject()
        receipt = close_with_receipt(c)
        consume = fn -> FP004Lab.recover(c.subject, c.owner, receipt) end

        assert {:reply_lost, {:error, :denied}} =
                 OrderedRace.lose_replies(Authority, consume, consume)

        assert %{closed_at: nil, recovery_receipt: nil, session_id: session} = authority(c)
        refute session == c.credentials.session
        assert {:error, :denied} = consume.()
        assert authority(c).session_id == session
        assert {:error, :denied} = FP004Lab.history(c.subject, c.credentials)
        assert {:ok, []} = FP004Lab.history(c.subject, %{c.credentials | session: session})
      end)
    end

    test "suppression fences both issuance and consumption in either commit order" do
      Sandbox.unboxed_run(Repo, fn ->
        for operation <- [:issue, :consume], suppression_first <- [true, false] do
          c = FP004Lab.Fixture.subject()
          receipt = close_with_receipt(c)
          suppress = fn -> FP004Lab.suppress(c.subject, c.owner) end
          issue = fn -> FP004Lab.recovery_receipt(c.subject, c.owner, true) end
          consume = fn -> FP004Lab.recover(c.subject, c.owner, receipt) end
          effect = if operation == :issue, do: issue, else: consume

          cond do
            suppression_first ->
              assert {:ok, {:error, :denied}} = OrderedRace.run(Authority, suppress, effect)
              assert authority(c).recovery_receipt == receipt

            operation == :issue ->
              assert {{:ok, latest}, :ok} = OrderedRace.run(Authority, issue, suppress)
              assert authority(c).recovery_receipt == latest
              assert {:error, :denied} = FP004Lab.recover(c.subject, c.owner, latest)

            operation == :consume ->
              # Drop both acknowledgements after commit, then retry the original receipt.
              assert {:reply_lost, :reply_lost} =
                       OrderedRace.lose_replies(Authority, consume, fn ->
                         {:ok, :ok = suppress.()}
                       end)
          end

          row = authority(c)
          assert row.suppressed

          if operation == :consume and not suppression_first do
            assert is_nil(row.closed_at)
            assert is_nil(row.recovery_receipt)
            refute row.session_id == c.credentials.session
          else
            assert row.closed_at
            assert row.session_id == c.credentials.session
          end

          assert {:error, :denied} = consume.()
          assert {:error, :denied} = issue.()
          assert {:error, :denied} = FP004Lab.history(c.subject, c.credentials)

          assert {:error, :denied} =
                   FP004Lab.history(c.subject, %{c.credentials | session: row.session_id})
        end
      end)
    end

    test "retirement excludes closure and reuse of a previous recovery receipt", c do
      receipt = close_with_receipt(c)
      {:ok, session} = FP004Lab.recover(c.subject, c.owner, receipt)
      {:ok, approval} = FP004Lab.review_empty(c.subject, c.owner)
      :ok = FP004Lab.apply_empty(c.subject, c.owner, approval)
      assert {:error, :denied} = FP004Lab.close(c.subject, c.owner, session)
      assert {:error, :denied} = FP004Lab.recovery_receipt(c.subject, c.owner, true)
      assert {:error, :denied} = FP004Lab.recover(c.subject, c.owner, receipt)
      assert authority(c).session_id == session
      assert {:error, :denied} = FP004Lab.history(c.subject, %{c.credentials | session: session})
    end

    test "the private generic action denies authorized callers while the wrapper guards transitions",
         c do
      row = authority(c)

      assert {:error, %Ash.Error.Forbidden{}} =
               Ash.update(row, %{suppressed: true}, action: :change, authorize?: true)

      refute authority(c).suppressed
      assert {:error, :denied} = FP004Lab.suppress(c.subject, Ecto.UUID.generate())
      assert :ok = FP004Lab.suppress(c.subject, c.owner)
      assert authority(c).suppressed
    end

    test "the fixture's elapsed recovery window starts at closure and ends exactly at day thirty" do
      closed = ~U[2026-01-01 00:00:00.123456Z]
      cutoff = ~U[2026-01-31 00:00:00.123456Z]
      refute FP004Lab.within_window?(closed, DateTime.add(closed, -1, :microsecond))
      assert FP004Lab.within_window?(closed, closed)
      assert FP004Lab.within_window?(closed, DateTime.add(cutoff, -1, :microsecond))
      refute FP004Lab.within_window?(closed, cutoff)
      refute FP004Lab.within_window?(closed, DateTime.add(cutoff, 1, :microsecond))
    end

    defp close_with_receipt(c) do
      :ok = FP004Lab.close(c.subject, c.owner, c.credentials.session)
      {:ok, receipt} = FP004Lab.recovery_receipt(c.subject, c.owner, true)
      receipt
    end

    defp authority(c) do
      require Ash.Query
      Authority |> Ash.Query.filter(subject_id == ^c.subject) |> Ash.read_one!(authorize?: false)
    end

    test "owner withdrawal is independent of closure order, even after recovery" do
      Sandbox.unboxed_run(Repo, fn ->
        for closure_first <- [true, false] do
          c = FP004Lab.Fixture.subject()
          close = fn -> FP004Lab.close(c.subject, c.owner, c.credentials.session) end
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

    for order <- [:withdraw_first, :recover_first] do
      test "withdrawal and recovery preserve history and right, #{order}" do
        Sandbox.unboxed_run(Repo, fn ->
          c = FP004Lab.Fixture.subject()
          assert {:ok, original} = FP004Lab.write(c.subject, c.credentials, c.input)
          receipt = close_with_receipt(c)
          withdraw = fn -> FP004Lab.withdraw(c.subject, c.owner, c.credentials.purpose) end
          recover = fn -> FP004Lab.recover(c.subject, c.owner, receipt) end

          case unquote(order) do
            :withdraw_first ->
              assert {:ok, {:ok, _}} = OrderedRace.run(Authority, withdraw, recover)

            :recover_first ->
              assert {{:ok, _}, :ok} = OrderedRace.run(Authority, recover, withdraw)
          end

          row = authority(c)
          assert is_nil(row.closed_at) and is_nil(row.recovery_receipt)
          refute row.purpose_active
          assert row.used_purposes == [c.credentials.purpose]
          assert row.right_id == c.credentials.right
          refute row.session_id == c.credentials.session
          assert {:error, :denied} = recover.()
          assert {:error, :denied} = withdraw.()
          assert authority(c).session_id == row.session_id
          recovered = %{c.credentials | session: row.session_id}
          assert {:error, :denied} = FP004Lab.history(c.subject, recovered)
          fresh = Ash.UUID.generate()
          assert :ok = FP004Lab.grant(c.subject, c.owner, fresh)
          current = %{recovered | purpose: fresh}

          assert {:error, :denied} =
                   FP004Lab.history(c.subject, %{c.credentials | purpose: fresh})

          assert {:ok, ^original} = FP004Lab.write(c.subject, current, c.input)

          withdrawal = %{
            operation_id: Ash.UUID.generate(),
            kind: :retraction,
            parent_id: original.id,
            effective_at: c.input.effective_at
          }

          assert {:ok, event} = FP004Lab.write(c.subject, current, withdrawal)
          assert is_nil(event.value)
          assert event.right_ref == original.right_ref
          refute event.session_ref == original.session_ref
          refute event.purpose_ref == original.purpose_ref
          assert {:ok, [^original, ^event]} = FP004Lab.history(c.subject, current)
        end)
      end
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
