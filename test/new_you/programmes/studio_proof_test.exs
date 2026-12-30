# This committed-state proof relies on disposal of the entire isolated allocation.
if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.StudioProof do
    use ExUnit.Case, async: false
    alias NewYou.{Identity, Programmes, Repo}
    alias NewYou.Identity.Studio
    alias NewYou.Proof.{P813HoldFixture, PrivilegedAccessSeam}
    alias Ecto.Adapters.SQL.Sandbox

    setup do
      System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
      :ok = NewYou.LocalConfig.verify_disposable_test!(NewYou.LocalConfig.repo(:test))

      for {key, value} <- [
            studio_proof_enabled: true,
            identity_registration_binding_keys: %{
              active_version: "studio",
              keys: %{"studio" => :crypto.strong_rand_bytes(32)}
            },
            identity_mfa_keyring: %{
              active_version: "studio",
              keys: %{"studio" => :crypto.strong_rand_bytes(32)}
            },
            identity_token_signing_secret: :crypto.strong_rand_bytes(32),
            communications_keyring: %{
              active: "studio",
              keys: %{"studio" => :crypto.strong_rand_bytes(32)}
            }
          ] do
        previous = Application.fetch_env(:new_you, key)
        Application.put_env(:new_you, key, value)

        on_exit(fn ->
          case previous do
            {:ok, old} -> Application.put_env(:new_you, key, old)
            :error -> Application.delete_env(:new_you, key)
          end
        end)
      end

      :ok
    end

    test "S4: setup is stable and does not permit anonymous reads or writes" do
      Sandbox.unboxed_run(Repo, fn ->
        a = Ecto.UUID.generate()
        b = Ecto.UUID.generate()
        for id <- [a, b, a], do: assert({:ok, ^id} = Programmes.establish_fixture(id))

        for id <- [a, b] do
          assert {:error, :forbidden} = Programmes.read_assigned(%{}, id)

          assert {:error, :forbidden} =
                   Programmes.rename(%{}, id, %{working_name: "Draft"}, Ecto.UUID.generate())

          assert {:ok, %{id: ^id, working_name: nil, empty: true, published: false}} =
                   Programmes.fixture_state(id)
        end
      end)
    end

    defp elevate(member, purpose) do
      time = PrivilegedAccessSeam.timestamp() + 30
      Process.put(PrivilegedAccessSeam, time)
      code = NimbleTOTP.verification_code(member.secret, time: time)
      Identity.step_up_privileged(member.credentials, member.password, code, purpose)
    end

    alias NewYou.Proof.AuditSeam
    alias NewYou.Audit.{EvidenceObligation, EvidenceRecord, StudioEvent}
    require Ash.Query

    defp setup_assignment(seconds \\ 600, management_seconds \\ 3600) do
      {:ok, id} = Programmes.establish_fixture(Ecto.UUID.generate())
      [writer, manager, revoker] = for _ <- 1..3, do: P813HoldFixture.factor_member()
      root = P813HoldFixture.member()
      {:ok, approve} = Studio.provision(manager.id, root.id, id, :approve, management_seconds)
      {:ok, revoke} = Studio.provision(revoker.id, root.id, id, :revoke, management_seconds)
      {:ok, :ok} = elevate(writer, :studio_authoring)
      {:ok, :ok} = elevate(manager, :studio_management)
      {:ok, :ok} = elevate(revoker, :studio_management)
      expiry = DateTime.add(DateTime.utc_now(), seconds)
      {:ok, decision} = Studio.approve(manager.credentials, approve, writer.id, id, expiry)

      %{
        id: id,
        writer: writer,
        manager: manager,
        revoker: revoker,
        root: root.id,
        approve: approve,
        revoke: revoke,
        decision: decision,
        expiry: expiry
      }
    end

    defp issue(f), do: Studio.issue(f.manager.credentials, f.approve, f.decision, f.id)
    defp revoke(f, grant), do: Studio.revoke(f.revoker.credentials, f.revoke, grant, f.id)

    defp rename(f, key, name),
      do: Programmes.rename(f.writer.credentials, f.id, %{working_name: name}, key)

    defp fresh(fun),
      do: Task.async(fn -> Sandbox.unboxed_run(Repo, fun) end) |> Task.await(10_000)

    defp state(f), do: fresh(fn -> Programmes.fixture_state(f.id) end)
    defp grant!(id), do: Ash.get!(Identity.IdentityGrant, id, authorize?: false)

    defp obligations(id),
      do: EvidenceObligation |> Ash.Query.filter(grant_id == ^id) |> Ash.read!(authorize?: false)

    defp events(programme, operation) do
      fresh(fn ->
        StudioEvent
        |> Ash.Query.filter(programme_id == ^programme and operation == ^operation)
        |> Ash.Query.sort(created_at: :asc, id: :asc)
        |> Ash.read!(authorize?: false)
      end)
    end

    defp fresh_grants(ids), do: fresh(fn -> Enum.map(ids, &grant!/1) end)

    defp author_rows(subject) do
      fresh(fn ->
        Identity.IdentityGrant
        |> Ash.Query.filter(subject_account_id == ^subject and role == :programme_author)
        |> Ash.Query.sort(:id)
        |> Ash.read!(authorize?: false)
      end)
    end

    defp decision(id),
      do: fresh(fn -> Ash.get!(Identity.StudioDecision, id, authorize?: false) end)

    defp receipt(id) do
      fresh(fn ->
        Ash.get!(Programmes.RenameReceipt, id, authorize?: false, not_found_error?: false)
      end)
    end

    test "S2: an unused decision binds its original approver and expires before issuance" do
      Sandbox.unboxed_run(Repo, fn ->
        f = setup_assignment(60)
        {:ok, other} = Studio.provision(f.revoker.id, f.root, f.id, :approve)
        original = decision(f.decision)
        scopes = fresh_grants([f.approve, other])

        for condition <- [:other_approver, :expired] do
          actor =
            if condition == :other_approver,
              do: %{f | manager: f.revoker, approve: other},
              else: f

          if condition == :expired, do: Process.put(:studio_time, f.expiry)
          assert {:error, :forbidden} = issue(actor)
          assert original == decision(f.decision)
          assert [] == author_rows(f.writer.id)
          assert scopes == fresh_grants([f.approve, other])

          assert %{outcome: :denied, actor_id: id, authority_id: scope, reference_id: ref} =
                   List.last(events(f.id, :issue))

          assert {id, scope, ref} == {actor.manager.id, actor.approve, f.decision}

          assert {:ok, _} =
                   Studio.approve(
                     actor.manager.credentials,
                     actor.approve,
                     f.root,
                     f.id,
                     DateTime.add(f.expiry, 60)
                   )
        end
      end)
    end

    test "S2: no earlier pending decision survives another approver's assignment and narrowing" do
      Sandbox.unboxed_run(Repo, fn ->
        for transition <- [:revoke, :withdraw, :expire] do
          f = setup_assignment()
          other = P813HoldFixture.factor_member()
          {:ok, scope} = Studio.provision(other.id, f.root, f.id, :approve)
          {:ok, :ok} = elevate(other, :studio_management)
          expiry = DateTime.add(DateTime.utc_now(), 60)
          {:ok, decision} = Studio.approve(other.credentials, scope, f.writer.id, f.id, expiry)
          {:ok, grant} = Studio.issue(other.credentials, scope, decision, f.id)

          case transition do
            :revoke ->
              assert {:ok, ^grant} = revoke(f, grant)

            :withdraw ->
              assert {:ok, ^decision} = Studio.withdraw(other.credentials, scope, decision, f.id)

            :expire ->
              Process.put(:studio_time, expiry)
              assert {:ok, ^grant} = Studio.expire(f.revoker.credentials, f.revoke, grant, f.id)
          end

          assert {:error, :forbidden} = issue(f)
          assert [%{id: ^grant, state: :revoked}] = author_rows(f.writer.id)

          {:ok, replacement} =
            Studio.approve(f.manager.credentials, f.approve, f.writer.id, f.id, f.expiry)

          assert {:ok, ^grant} = revoke(f, grant)
          assert {:ok, new_id} = issue(%{f | decision: replacement})
          assert {:ok, ^grant} = revoke(f, grant)
          assert [%{state: :revoked}, %{state: :active}] = fresh_grants([grant, new_id])
          Process.delete(:studio_time)
        end
      end)
    end

    test "S2: matching actor with alternate operation or target cannot approve, issue, revoke or replay" do
      Sandbox.unboxed_run(Repo, fn ->
        f = setup_assignment()
        {:ok, b} = Programmes.establish_fixture(Ecto.UUID.generate())
        {:ok, approve_b} = Studio.provision(f.manager.id, f.root, b, :approve)
        {:ok, revoke_a} = Studio.provision(f.manager.id, f.root, f.id, :revoke)
        {:ok, revoke_b} = Studio.provision(f.manager.id, f.root, b, :revoke)
        credentials = f.manager.credentials

        for wrong <- [revoke_a, approve_b] do
          assert {:error, :forbidden} =
                   Studio.approve(credentials, wrong, f.writer.id, f.id, f.expiry)

          assert {:error, :forbidden} = Studio.issue(credentials, wrong, f.decision, f.id)
          assert [] == author_rows(f.writer.id)
        end

        {:ok, grant} = issue(f)

        for phase <- [:active, :revoked] do
          assert [%{state: ^phase} = expected] = fresh_grants([grant])

          for wrong <- [f.approve, revoke_b] do
            assert {:error, :forbidden} = Studio.revoke(credentials, wrong, grant, f.id)
            assert [^expected] = fresh_grants([grant])
          end

          assert {:ok, ^grant} = Studio.revoke(credentials, revoke_a, grant, f.id)
        end

        assert [_] = fresh(fn -> obligations(grant) end)
      end)
    end

    test "S5: a sustained Audit outage preserves known E1 rejections and leaves uncertainty open" do
      Sandbox.unboxed_run(Repo, fn ->
        f = setup_assignment()
        actor = f.manager.id
        session = f.manager.credentials.session_id
        prior = fresh(fn -> Ash.get!(Identity.Session, session, authorize?: false).step_up_at end)

        [%{outcome: :admitted, attempt_id: completed}, %{outcome: :succeeded}] =
          events(f.id, :provision_approve)

        {:ok, unknown} = StudioEvent.start(:issue, actor, f.id, f.approve, f.decision)

        Process.put(AuditSeam, fn
          point when point in [:studio_denial, :studio_denial_due] ->
            send(self(), point)
            raise "capture offline"

          _ ->
            :ok
        end)

        assert {:error, :evidence_unavailable} =
                 Studio.issue(f.manager.credentials, f.approve, Ecto.UUID.generate(), f.id)

        assert {:error, :evidence_unavailable} =
                 Identity.PrivilegedAccess.step_up(
                   f.manager.credentials,
                   "",
                   "000000",
                   :studio_management
                 )

        Process.delete(AuditSeam)

        for _ <- 1..2 do
          assert_received :studio_denial
          assert_received :studio_denial_due
        end

        assert [] == author_rows(f.writer.id)

        assert prior ==
                 fresh(fn ->
                   Ash.get!(Identity.Session, session, authorize?: false).step_up_at
                 end)

        {:ok, pending} = fresh(fn -> StudioEvent.incomplete_admissions(actor) end)

        assert {:ok, tail} =
                 fresh(fn -> StudioEvent.incomplete_admissions(actor, hd(pending).id) end)

        assert tail == tl(pending)
        assert Enum.any?(pending, &(&1.attempt_id == unknown.attempt_id))
        known = Enum.reject(pending, &(&1.attempt_id == unknown.attempt_id))
        assert length(known) == 2

        assert {:error, :unresolved} ==
                 fresh(fn -> StudioEvent.recover_denial(unknown.attempt_id) end)

        assert {:error, :already_succeeded} ==
                 fresh(fn -> StudioEvent.recover_denial(completed) end)

        assert [:admitted, :succeeded] == outcomes(completed)

        for event <- known do
          assert [:admitted] == outcomes(event.attempt_id)

          for _ <- 1..2 do
            assert :ok == fresh(fn -> StudioEvent.recover_denial(event.attempt_id) end)
          end

          assert [:admitted, :denied] == outcomes(event.attempt_id)
        end

        assert {:ok, [%{attempt_id: attempt}]} =
                 fresh(fn -> StudioEvent.incomplete_admissions(actor) end)

        assert attempt == unknown.attempt_id
        assert [:admitted] == outcomes(attempt)
        assert [] == author_rows(f.writer.id)

        assert prior ==
                 fresh(fn ->
                   Ash.get!(Identity.Session, session, authorize?: false).step_up_at
                 end)
      end)
    end

    defp outcomes(attempt) do
      fresh(fn ->
        StudioEvent
        |> Ash.Query.filter(attempt_id == ^attempt)
        |> Ash.read!(authorize?: false)
        |> Enum.map(& &1.outcome)
        |> Enum.sort()
      end)
    end

    test "S5: a missing denial outcome is recoverable without repeating either protected operation" do
      Sandbox.unboxed_run(Repo, fn ->
        f = setup_assignment()
        actor = f.manager.id
        session = f.manager.credentials.session_id
        prior = fresh(fn -> Ash.get!(Identity.Session, session, authorize?: false).step_up_at end)

        Process.put(AuditSeam, fn
          :studio_denial -> raise "denial capture offline"
          _ -> :ok
        end)

        assert {:error, :evidence_unavailable} =
                 Studio.issue(f.manager.credentials, f.approve, Ecto.UUID.generate(), f.id)

        assert {:error, :evidence_unavailable} =
                 Identity.PrivilegedAccess.step_up(
                   f.manager.credentials,
                   "",
                   "000000",
                   :studio_management
                 )

        Process.delete(AuditSeam)

        due =
          fresh(fn ->
            StudioEvent
            |> Ash.Query.filter(actor_id == ^actor and outcome == :denial_due)
            |> Ash.read!(authorize?: false)
          end)

        assert Enum.sort(Enum.map(due, & &1.operation)) == [:issue, :studio_management]

        for event <- due do
          for _ <- 1..2,
              do: assert(:ok == fresh(fn -> StudioEvent.recover_denial(event.attempt_id) end))

          records =
            fresh(fn ->
              StudioEvent
              |> Ash.Query.filter(attempt_id == ^event.attempt_id)
              |> Ash.read!(authorize?: false)
            end)

          assert Enum.sort(Enum.map(records, & &1.outcome)) == [:admitted, :denial_due, :denied]
          assert Enum.all?(records, &(&1.operation == event.operation and &1.actor_id == actor))
        end

        assert [] == author_rows(f.writer.id)

        assert prior ==
                 fresh(fn ->
                   Ash.get!(Identity.Session, session, authorize?: false).step_up_at
                 end)
      end)
    end

    test "S5: manager provisioning binds the requested scope before assignment and on denial" do
      Sandbox.unboxed_run(Repo, fn ->
        f = setup_assignment()

        for {scope, operation, member} <- [
              {:approve, :provision_approve, f.manager},
              {:revoke, :provision_revoke, f.revoker}
            ] do
          assert {:error, _} = Studio.provision(member.id, member.id, f.id, scope)
          records = events(f.id, operation)

          assert Enum.sort(Enum.map(records, & &1.outcome)) == [
                   :admitted,
                   :admitted,
                   :denied,
                   :succeeded
                 ]

          for {_attempt, pair} <- Enum.group_by(records, & &1.attempt_id) do
            assert length(pair) == 2
            assert Enum.any?(pair, &(&1.outcome == :admitted and &1.reference_id == member.id))
          end
        end
      end)
    end

    test "S3/S5: withdrawal, lost acknowledgement, independent reissue and single recovery" do
      Sandbox.unboxed_run(Repo, fn ->
        f = setup_assignment()
        {:ok, grant} = issue(f)
        key = Ecto.UUID.generate()

        assert :ack_lost =
                 fresh(fn ->
                   {:ok, _} = rename(f, key, "First")
                   :ack_lost
                 end)

        assert {:ok, %{working_name: "First"}} = fresh(fn -> rename(f, key, "First") end)
        assert {:error, _} = rename(f, key, "Changed")
        assert {:ok, _} = rename(f, Ecto.UUID.generate(), "Later")
        assert {:ok, %{working_name: "Later"}} = rename(f, key, "First")

        Process.put(AuditSeam, fn
          :studio_outcome -> raise "outcome unavailable"
          _ -> :ok
        end)

        failure_key = Ecto.UUID.generate()
        assert {:error, _} = rename(f, failure_key, "Rollback")
        Process.delete(AuditSeam)
        assert {:ok, %{working_name: "Later"}} = state(f)

        assert [%{outcome: :denied, reason: :access_denied, retention_category: "security"}] =
                 fresh(fn ->
                   StudioEvent
                   |> Ash.Query.filter(reference_id == ^failure_key)
                   |> Ash.read!(authorize?: false)
                 end)

        assert {:ok, []} = Ash.read(StudioEvent)

        refute Enum.any?(
                 Ash.Resource.Info.attributes(StudioEvent),
                 &(&1.name in [:working_name, :name, :password, :token, :secret, :payload])
               )

        assert {:ok, _} = Studio.withdraw(f.manager.credentials, f.approve, f.decision, f.id)
        assert {:error, _} = fresh(fn -> rename(f, key, "First") end)
        assert {:error, _} = issue(f)
        assert {:error, _} = Programmes.read_assigned(f.writer.credentials, f.id)
        assert {:ok, _} = revoke(f, grant)
        assert [%{state: :open} = obligation] = fresh(fn -> obligations(grant) end)

        for _ <- 1..2 do
          fresh(fn ->
            NewYou.Audit.materialize_registration_evidence(%{primary_key: %{id: obligation.id}},
              authorize?: false
            )
          end)
        end

        assert 1 ==
                 fresh(fn ->
                   EvidenceRecord
                   |> Ash.Query.filter(obligation_id == ^obligation.id)
                   |> Ash.count!(authorize?: false)
                 end)

        {:ok, new} = Studio.approve(f.manager.credentials, f.approve, f.writer.id, f.id, f.expiry)
        {:ok, replacement} = issue(%{f | decision: new})
        assert replacement != grant
        {:ok, :ok} = elevate(f.writer, :studio_authoring)
        assert {:ok, _} = revoke(f, grant)
        assert {:error, _} = rename(f, key, "First")
        assert {:ok, _} = rename(f, Ecto.UUID.generate(), "Recovered")
        assert grant!(grant).state == :revoked
        assert grant!(replacement).state == :active
        assert [_] = obligations(grant)

        assert [_ | _] =
                 StudioEvent
                 |> Ash.Query.filter(
                   programme_id == ^f.id and operation == :rename and outcome == :denied
                 )
                 |> Ash.read!(authorize?: false)
      end)
    end

    alias NewYou.Proof.{Concurrent, P805, Scenario}

    defp contend(first, second, during \\ fn -> :ok end) do
      parent = self()

      callbacks = %{
        first: fn ->
          Process.put(AuditSeam, fn
            :studio_outcome ->
              send(parent, {:holding, self(), P805.scalar("SELECT pg_backend_pid()")})

              receive do
                :commit -> :ok
              after
                5_000 -> raise "commit barrier timed out"
              end

            _ ->
              :ok
          end)

          elem(first.(), 0)
        end,
        second: fn ->
          send(parent, {:ready, self(), P805.scalar("SELECT pg_backend_pid()")})

          receive do
            :start -> elem(second.(), 0)
          after
            5_000 -> raise "start barrier timed out"
          end
        end
      }

      task =
        Task.async(fn ->
          scenario = Scenario.start()

          try do
            Concurrent.run(scenario, callbacks, timeout: 10_000)
          after
            Scenario.stop(scenario)
          end
        end)

      assert_receive {:holding, holder, a}, 5_000
      assert_receive {:ready, waiter, b}, 5_000
      assert a != b
      send(waiter, :start)
      wait_until_blocked(a, b, System.monotonic_time(:millisecond) + 2500)
      during.()
      send(holder, :commit)

      assert {:ok,
              %{
                outcomes: %{
                  first: %{backend_pid: ^a, outcome: left},
                  second: %{backend_pid: ^b, outcome: right}
                }
              }} = Task.await(task, 12_000)

      {left, right}
    end

    defp wait_until_blocked(a, b, deadline) do
      unless P805.scalar("SELECT $1::integer = ANY(pg_blocking_pids($2))", [a, b]) do
        assert System.monotonic_time(:millisecond) < deadline
        wait_until_blocked(a, b, deadline)
      end
    end

    test "S4: PostgreSQL orders the owner write and revocation in both directions" do
      Sandbox.unboxed_run(Repo, fn ->
        for first <- [:write, :revoke, :withdraw] do
          f = setup_assignment()
          {:ok, grant} = issue(f)
          key = Ecto.UUID.generate()
          write = fn -> rename(f, key, "Ordered") end
          revoke = fn -> revoke(f, grant) end
          withdraw = fn -> Studio.withdraw(f.manager.credentials, f.approve, f.decision, f.id) end

          case first do
            :write -> assert {:ok, :ok} = contend(write, revoke)
            :revoke -> assert {:ok, :error} = contend(revoke, write)
            :withdraw -> assert {:ok, :error} = contend(withdraw, write)
          end

          expected = if first == :write, do: "Ordered"
          assert {:ok, %{working_name: ^expected, empty: true, published: false}} = state(f)
          assert :revoked == fresh(fn -> grant!(grant).state end)
          assert [_] = fresh(fn -> obligations(grant) end)
          operation = if first == :withdraw, do: :withdraw, else: :revoke
          target = if first == :withdraw, do: f.decision, else: grant
          assert [%{outcome: :succeeded, reference_id: ^target}] = events(f.id, operation)
          expected_result = if first == :write, do: :succeeded, else: :denied
          assert [%{outcome: ^expected_result, reference_id: ^key}] = events(f.id, :rename)
          assert {:error, _} = write.()
        end
      end)
    end

    defp remove_scope(f, id) do
      Ash.update(grant!(id), %{actor_id: f.root, reason_code: :security_review},
        action: :revoke,
        authorize?: false
      )
    end

    defp hold_change(fun) do
      Ash.transact(Identity.IdentityGrant, fn ->
        {:ok, _} = fun.()
        AuditSeam.checkpoint(:studio_outcome)
        :ok
      end)
    end

    test "S4: manager scope and Programme state change under a blocked request" do
      Sandbox.unboxed_run(Repo, fn ->
        f = setup_assignment()

        assert {:ok, :error} =
                 contend(fn -> hold_change(fn -> remove_scope(f, f.approve) end) end, fn ->
                   issue(f)
                 end)

        assert [] ==
                 fresh(fn ->
                   Identity.IdentityGrant
                   |> Ash.Query.filter(studio_decision_id == ^f.decision)
                   |> Ash.read!(authorize?: false)
                 end)

        assert [
                 %{outcome: :admitted, attempt_id: admission},
                 %{outcome: :denied, attempt_id: rejection}
               ] = events(f.id, :issue)

        assert admission == rejection
        g = setup_assignment()
        {:ok, grant} = issue(g)

        assert {:ok, :error} =
                 contend(fn -> hold_change(fn -> remove_scope(g, g.revoke) end) end, fn ->
                   revoke(g, grant)
                 end)

        assert :active == fresh(fn -> grant!(grant).state end)
        assert [] == fresh(fn -> obligations(grant) end)
        assert [%{outcome: :denied, reference_id: ^grant}] = events(g.id, :revoke)

        assert {:ok, :error} =
                 contend(
                   fn -> hold_change(fn -> Programmes.change_eligibility(g.id, false) end) end,
                   fn -> rename(g, Ecto.UUID.generate(), "Blocked") end
                 )

        assert {:ok, %{empty: false, working_name: nil}} = state(g)
        assert [%{outcome: :denied}] = events(g.id, :rename)
      end)
    end

    test "S3: losing structural eligibility bars access but never prevents narrowing" do
      Sandbox.unboxed_run(Repo, fn ->
        for operation <- [:revoke, :withdraw, :expire] do
          f = setup_assignment(60)
          {:ok, grant} = issue(f)
          {:ok, _} = Programmes.change_eligibility(f.id, false)
          assert [%{state: :active}] = fresh_grants([grant])
          assert [] == fresh(fn -> obligations(grant) end)
          assert {:error, :forbidden} = Programmes.read_assigned(f.writer.credentials, f.id)
          assert {:error, :forbidden} = rename(f, Ecto.UUID.generate(), "Ineligible")

          assert {:error, :forbidden} =
                   Studio.approve(f.manager.credentials, f.approve, f.revoker.id, f.id, f.expiry)

          case operation do
            :revoke ->
              assert {:ok, ^grant} = revoke(f, grant)

            :withdraw ->
              assert {:ok, _} =
                       Studio.withdraw(f.manager.credentials, f.approve, f.decision, f.id)

            :expire ->
              Process.put(:studio_time, f.expiry)
              assert {:ok, ^grant} = Studio.expire(f.revoker.credentials, f.revoke, grant, f.id)
          end

          target = if operation == :withdraw, do: f.decision, else: grant
          assert [%{outcome: :succeeded, reference_id: ^target}] = events(f.id, operation)
          assert [%{state: :revoked}] = fresh_grants([grant])
          assert [%{state: :open, grant_id: ^grant}] = fresh(fn -> obligations(grant) end)
          assert {:ok, %{empty: false, working_name: nil}} = state(f)
          Process.delete(:studio_time)
          {:ok, _} = Programmes.change_eligibility(f.id, true)
          {:ok, :ok} = elevate(f.writer, :studio_authoring)
          assert {:error, :forbidden} = Programmes.read_assigned(f.writer.credentials, f.id)
          assert {:error, :forbidden} = rename(f, Ecto.UUID.generate(), "Old assignment")
          assert {:ok, %{empty: true, working_name: nil}} = state(f)
          assert [%{state: :revoked}] = fresh_grants([grant])
        end
      end)
    end

    test "S4/S5: final boundary denies elapsed assignment, elevation or disabled entry" do
      Sandbox.unboxed_run(Repo, fn ->
        for {condition, seconds} <- [grant: 60, elevation: 600, disabled: 600] do
          f = setup_assignment(seconds)
          {:ok, grant} = issue(f)
          key = Ecto.UUID.generate()
          original = Ecto.UUID.generate()
          assert {:ok, _} = rename(f, original, "Committed")
          assert %{grant_id: ^grant} = saved = receipt(original)
          assert [success] = events(f.id, :rename)
          assert success.outcome == :succeeded

          Process.put(AuditSeam, fn
            :studio_outcome ->
              case condition do
                :disabled -> Application.put_env(:new_you, :studio_proof_enabled, false)
                :grant -> Process.put(:studio_time, f.expiry)
                :elevation -> Process.put(:studio_time, DateTime.add(DateTime.utc_now(), 301))
              end

            _ ->
              :ok
          end)

          assert {:error, _} = rename(f, key, "Too late")
          Process.delete(AuditSeam)
          assert {:error, _} = Programmes.read_assigned(f.writer.credentials, f.id)
          assert {:ok, %{working_name: "Committed"}} = state(f)
          assert saved == receipt(original)
          assert is_nil(receipt(key))

          assert [^success, %{outcome: :denied, reference_id: ^key} = denial] =
                   events(f.id, :rename)

          if condition == :grant do
            Process.put(AuditSeam, fn
              :studio_e2 -> raise "expiry obligation unavailable"
              _ -> :ok
            end)

            assert {:error, _} = Studio.expire(f.revoker.credentials, f.revoke, grant, f.id)
            Process.delete(AuditSeam)
            assert :active == fresh(fn -> grant!(grant).state end)
            assert [] == fresh(fn -> obligations(grant) end)
            assert {:error, _} = Programmes.read_assigned(f.writer.credentials, f.id)
            assert {:ok, ^grant} = Studio.expire(f.revoker.credentials, f.revoke, grant, f.id)
            assert [_] = fresh(fn -> obligations(grant) end)

            assert [
                     %{outcome: :denied, reference_id: ^grant},
                     %{outcome: :succeeded, reference_id: ^grant}
                   ] = events(f.id, :expire)
          end

          if condition == :disabled do
            assert {:error, :forbidden} = rename(f, key, "Too late")
            assert {:error, :forbidden} = rename(f, original, "Committed")
            assert [^success, ^denial] = events(f.id, :rename)
          end

          Application.put_env(:new_you, :studio_proof_enabled, true)
          Process.delete(:studio_time)

          if condition == :disabled do
            assert {:ok, %{working_name: "Committed"}} = rename(f, original, "Committed")
            assert {:ok, _} = rename(f, Ecto.UUID.generate(), "Recovered")
            assert {:ok, %{working_name: "Recovered"}} = rename(f, original, "Committed")
            assert saved == receipt(original)
            assert is_nil(receipt(key))
            assert {:ok, %{working_name: "Recovered"}} = state(f)

            assert [
                     ^success,
                     ^denial,
                     %{outcome: :succeeded},
                     %{outcome: :succeeded},
                     %{outcome: :succeeded}
                   ] = events(f.id, :rename)
          end
        end
      end)
    end

    test "S2/S3: superseded decisions, self approval, self revocation and lost management scope" do
      Sandbox.unboxed_run(Repo, fn ->
        f = setup_assignment()
        manager = f.manager.credentials
        assert {:error, _} = Studio.approve(manager, f.approve, f.manager.id, f.id, f.expiry)

        assert {:error, _} =
                 Studio.approve(manager, f.approve, f.writer.id, f.id, DateTime.utc_now())

        assert {:error, _} = Studio.issue(manager, f.approve, Ecto.UUID.generate(), f.id)
        {:ok, next} = Studio.approve(manager, f.approve, f.writer.id, f.id, f.expiry)
        assert {:error, _} = issue(f)
        current = %{f | decision: next}

        Process.put(AuditSeam, fn
          :studio_admission -> raise "admission failed"
          _ -> :ok
        end)

        previous = events(f.id, :issue)
        assert {:error, _} = issue(current)
        Process.delete(AuditSeam)
        assert [] == author_rows(f.writer.id)
        assert previous == events(f.id, :issue)
        assert is_nil(decision(next).withdrawn_at)
        {:ok, grant} = issue(current)
        {:ok, self_scope} = Studio.provision(f.writer.id, f.root, f.id, :revoke)
        {:ok, :ok} = elevate(f.writer, :studio_management)
        assert {:error, _} = Studio.revoke(f.writer.credentials, self_scope, grant, f.id)
        assert {:error, _} = Programmes.read_assigned(f.writer.credentials, f.id)
        {:ok, _} = remove_scope(f, f.approve)
        assert {:ok, ^grant} = revoke(f, grant)
        {:ok, _} = remove_scope(f, f.revoke)
        {:ok, :ok} = elevate(f.revoker, :studio_management)
        assert {:error, _} = revoke(f, grant)
        assert [_] = obligations(grant)
      end)
    end

    defp session(member),
      do: Ash.get!(Identity.Session, member.credentials.session_id, authorize?: false)

    test "S3: every protected operation requires its own current staff authority" do
      Sandbox.unboxed_run(Repo, fn ->
        for fault <- [
              :missing_mfa,
              :wrong_purpose,
              :stale_step_up,
              :expired_scope,
              :revoked_session,
              :idle,
              :absolute
            ] do
          ttl = if fault == :expired_scope, do: 60, else: 3600
          f = setup_assignment(7200, ttl)
          {:ok, old} = issue(f)
          {:ok, ^old} = revoke(f, old)
          {:ok, :ok} = elevate(f.writer, :studio_authoring)

          expires =
            if fault == :expired_scope, do: DateTime.add(DateTime.utc_now(), 60), else: f.expiry

          {:ok, active} =
            Studio.approve(f.manager.credentials, f.approve, f.writer.id, f.id, expires)

          {:ok, grant} = issue(%{f | decision: active})
          key = Ecto.UUID.generate()
          {:ok, _} = rename(f, key, "Original")

          {:ok, pending} =
            Studio.approve(f.manager.credentials, f.approve, f.root, f.id, f.expiry)

          short = P813HoldFixture.member()
          deadline = DateTime.add(DateTime.utc_now(), 60)

          {:ok, brief} =
            Studio.approve(f.manager.credentials, f.approve, short.id, f.id, deadline)

          {:ok, elapsed} = issue(%{f | decision: brief})
          target = %{f | decision: pending}
          before = protected_state(target, active, grant, old, key)

          deny_staff(f.writer, :studio_authoring, fault)
          assert {:error, :forbidden} = Programmes.read_assigned(f.writer.credentials, f.id)
          assert {:error, :forbidden} = rename(f, key, "Original")
          assert {:error, :forbidden} = rename(f, Ecto.UUID.generate(), "Denied")

          deny_staff(f.manager, :studio_management, fault)

          assert DateTime.after?(fresh(fn -> grant!(f.approve).expires_at end), Studio.now()) ==
                   (fault != :expired_scope)

          assert {:error, :forbidden} =
                   Studio.approve(f.manager.credentials, f.approve, f.root, f.id, f.expiry)

          assert {:error, :forbidden} = issue(target)

          assert {:error, :forbidden} =
                   Studio.withdraw(f.manager.credentials, f.approve, pending, f.id)

          deny_staff(f.revoker, :studio_management, fault)

          assert DateTime.after?(fresh(fn -> grant!(f.revoke).expires_at end), Studio.now()) ==
                   (fault != :expired_scope)

          assert {:error, :forbidden} = revoke(f, grant)
          assert {:error, :forbidden} = revoke(f, old)
          if DateTime.before?(Studio.now(), deadline), do: Process.put(:studio_time, deadline)

          assert {:error, :forbidden} =
                   Studio.expire(f.revoker.credentials, f.revoke, elapsed, f.id)

          assert [%{id: ^elapsed, state: :active}] = author_rows(short.id)
          assert [] == fresh(fn -> obligations(elapsed) end)
          assert before == protected_state(target, active, grant, old, key)
          Process.delete(:studio_time)
        end
      end)
    end

    defp protected_state(f, active, grant, old, key) do
      {state(f), receipt(key), decision(active), decision(f.decision), author_rows(f.root),
       author_rows(f.writer.id), fresh_grants([f.approve, f.revoke]),
       fresh(fn ->
         {obligations(grant), obligations(old), P805.account!(f.writer.id).security_version}
       end)}
    end

    defp deny_staff(member, purpose, fault) do
      Process.delete(:studio_time)

      case fault do
        :missing_mfa ->
          Ash.update!(P805.account!(member.id), %{mfa_enrollment_state: :disabled},
            action: :update_privileged_mfa,
            authorize?: false
          )

        :wrong_purpose ->
          other =
            if purpose == :studio_management, do: :studio_authoring, else: :studio_management

          assert {:ok, :ok} = elevate(member, other)

        :stale_step_up ->
          Process.put(:studio_time, session(member).step_up_expires_at)

        :expired_scope ->
          Process.put(:studio_time, DateTime.add(DateTime.utc_now(), 65))

        :revoked_session ->
          Ash.update!(session(member), %{}, action: :revoke, authorize?: false)
          assert :revoked == fresh(fn -> session(member).state end)
          assert {:error, _} = elevate(member, purpose)

        limit ->
          cross_staff_limit(member, purpose, limit)
      end
    end

    defp cross_staff_limit(member, purpose, limit) do
      initial = session(member)

      boundary =
        case limit do
          :idle ->
            DateTime.add(initial.last_seen_at, 900)

          :absolute ->
            for elapsed <- [720, 1440, 2160, 2880, 3540] do
              seen = DateTime.add(initial.created_at, elapsed) |> DateTime.truncate(:second)

              Ash.update!(
                session(member),
                %{last_seen_at: seen, idle_expires_at: DateTime.add(seen, 1800)},
                action: :touch,
                authorize?: false
              )
            end

            DateTime.add(initial.created_at, 3600)
        end

      Process.put(:studio_time, DateTime.add(boundary, -1))
      assert {:ok, :ok} = elevate(member, purpose)
      current = fresh(fn -> session(member) end)
      assert DateTime.after?(current.step_up_expires_at, boundary)
      assert DateTime.after?(current.idle_expires_at, boundary)
      if limit == :absolute, do: assert(DateTime.diff(boundary, current.last_seen_at) < 900)
      Process.put(:studio_time, boundary)
      assert {:error, _} = elevate(member, purpose)
      assert current == fresh(fn -> session(member) end)
    end

    test "S3: no staff privilege from another session, inactive MFA, old step-up or stale session" do
      Sandbox.unboxed_run(Repo, fn ->
        f = setup_assignment()
        {:ok, _} = issue(f)
        outsider = P813HoldFixture.factor_member()

        {:ok, _} =
          Ash.create(
            Identity.IdentityGrant,
            %{
              subject_account_id: outsider.id,
              target_account_id: outsider.id,
              approver_account_id: f.root,
              role: :assessment_author,
              scope: :author,
              reason_code: :security_review,
              starts_at: DateTime.utc_now(),
              expires_at: f.expiry
            },
            action: :provision_fixture_assessment,
            authorize?: false
          )

        {:ok, :ok} = elevate(outsider, :studio_authoring)
        assert {:error, _} = Programmes.read_assigned(outsider.credentials, f.id)
        {:ok, :ok} = elevate(f.writer, :assessment_review)
        assert {:error, _} = Programmes.read_assigned(f.writer.credentials, f.id)
        {:ok, :ok} = elevate(f.writer, :studio_authoring)
        wrong = %{f.writer.credentials | session_id: f.manager.credentials.session_id}
        assert {:error, _} = Programmes.read_assigned(wrong, f.id)
        assert {:error, _} = Programmes.read_assigned(f.manager.credentials, f.id)
        assert {:error, _} = Programmes.read_assigned(f.revoker.credentials, f.id)

        for attrs <- [
              %{working_name: ""},
              %{working_name: "x", published: true},
              %{working_name: "<x>"},
              %{working_name: " "}
            ] do
          assert {:error, _} =
                   Programmes.rename(f.writer.credentials, f.id, attrs, Ecto.UUID.generate())
        end

        assert {:ok, %{working_name: nil}} = state(f)

        for seconds <- [301, 901, 3601] do
          Process.put(:studio_time, DateTime.add(DateTime.utc_now(), seconds))
          assert {:error, _} = Programmes.read_assigned(f.writer.credentials, f.id)

          assert {:error, _} =
                   Studio.approve(f.manager.credentials, f.approve, f.writer.id, f.id, f.expiry)

          if seconds > 900, do: assert({:error, _} = elevate(f.writer, :studio_authoring))
        end

        Process.delete(:studio_time)

        {:ok, _} =
          Ash.update(
            Ash.get!(Identity.Session, f.writer.credentials.session_id, authorize?: false),
            %{},
            action: :logout,
            authorize?: false
          )

        assert {:error, _} = Programmes.read_assigned(f.writer.credentials, f.id)
        member = P813HoldFixture.member()

        assert {:error, _} =
                 Identity.step_up_privileged(
                   member.credentials,
                   member.password,
                   "000000",
                   :studio_management
                 )
      end)
    end

    test "S4: actual lock wait crosses the grant and step-up boundaries" do
      Sandbox.unboxed_run(Repo, fn ->
        for {seconds, elapsed} <- [{60, 61}, {600, 301}] do
          f = setup_assignment(seconds)
          {:ok, grant} = issue(f)

          holder = fn ->
            hold_change(fn -> Programmes.change_eligibility(f.id, true) end)
          end

          key = Ecto.UUID.generate()
          observer = self()

          writer = fn ->
            parent = self()

            Process.put(AuditSeam, fn
              :studio_locked ->
                receive do
                  {:advance, time} -> Process.put(:studio_time, time)
                after
                  3000 -> raise "clock boundary missing"
                end

              _ ->
                :ok
            end)

            send(observer, {:clock, parent})
            rename(f, key, "Waited")
          end

          assert {:ok, :error} =
                   contend(holder, writer, fn ->
                     assert_receive {:clock, pid}
                     send(pid, {:advance, DateTime.add(DateTime.utc_now(), elapsed)})
                   end)

          assert {:ok, %{working_name: nil}} = state(f)
          assert [%{outcome: :denied, reference_id: ^key}] = events(f.id, :rename)
          assert :active == fresh(fn -> grant!(grant).state end)
        end
      end)
    end

    test "S2: approval alone cannot author and assignment is scoped to one Programme" do
      Sandbox.unboxed_run(Repo, fn ->
        {:ok, a} = Programmes.establish_fixture(Ecto.UUID.generate())
        {:ok, b} = Programmes.establish_fixture(Ecto.UUID.generate())
        author = P813HoldFixture.factor_member()
        approver = P813HoldFixture.factor_member()
        root = P813HoldFixture.member()
        {:ok, manager} = Studio.provision(approver.id, root.id, a, :approve)

        Process.put(NewYou.Proof.AuditSeam, fn
          :studio_admission -> raise "admission outage"
          _ -> :ok
        end)

        assert {:error, _} = elevate(approver, :studio_management)
        Process.delete(NewYou.Proof.AuditSeam)

        assert is_nil(
                 Ash.get!(Identity.Session, approver.credentials.session_id, authorize?: false).step_up_at
               )

        assert {:ok, :ok} = elevate(approver, :studio_management)
        assert {:ok, :ok} = elevate(author, :studio_authoring)
        expires = DateTime.add(DateTime.utc_now(), 600)
        credentials = approver.credentials
        assert {:error, :forbidden} = Studio.approve(credentials, manager, author.id, b, expires)
        assert {:ok, decision} = Studio.approve(credentials, manager, author.id, a, expires)
        assert {:error, :forbidden} = Programmes.read_assigned(author.credentials, a)
        assert {:error, :forbidden} = Studio.issue(credentials, manager, decision, b)
        assert {:ok, grant} = Studio.issue(credentials, manager, decision, a)

        assert [%{outcome: :succeeded, attempt_id: attempt}] =
                 fresh(fn ->
                   StudioEvent
                   |> Ash.Query.filter(operation == :issue and reference_id == ^grant)
                   |> Ash.read!(authorize?: false)
                 end)

        assert [%{reference_id: ^decision, authority_id: ^manager, programme_id: ^a}] =
                 fresh(fn ->
                   StudioEvent
                   |> Ash.Query.filter(attempt_id == ^attempt and outcome == :admitted)
                   |> Ash.read!(authorize?: false)
                 end)

        assert {:error, :forbidden} = Studio.issue(credentials, manager, decision, a)
        assert {:ok, %{id: ^a}} = Programmes.read_assigned(author.credentials, a)
        assert {:error, :forbidden} = Programmes.read_assigned(author.credentials, b)

        assert {:ok, [%{id: ^a, actions: [:read, :rename]}]} =
                 Programmes.list_assigned(author.credentials)

        {:ok, other} = Studio.provision(approver.id, root.id, b, :approve)
        {:ok, second} = Studio.approve(credentials, other, author.id, b, expires)
        {:ok, grant_b} = Studio.issue(credentials, other, second, b)
        revoker = P813HoldFixture.factor_member()
        {:ok, revoke} = Studio.provision(revoker.id, root.id, a, :revoke)
        {:ok, :ok} = elevate(revoker, :studio_management)
        rc = revoker.credentials
        assert {:error, :forbidden} = Studio.approve(rc, revoke, author.id, a, expires)
        assert {:error, :forbidden} = Studio.issue(rc, revoke, decision, a)
        assert {:error, :forbidden} = Studio.revoke(credentials, manager, grant, a)
        assert {:error, :forbidden} = Studio.revoke(rc, revoke, grant_b, b)
        access = author.credentials
        request = Ecto.UUID.generate()

        assert {:ok, %{working_name: "First"}} =
                 Programmes.rename(access, a, %{working_name: "First"}, request)

        Process.put(NewYou.Proof.AuditSeam, fn
          :studio_outcome -> raise "evidence outage"
          _ -> :ok
        end)

        assert {:error, _} = Studio.revoke(rc, revoke, grant, a)
        Process.delete(NewYou.Proof.AuditSeam)
        assert {:ok, %{id: ^a}} = Programmes.read_assigned(access, a)

        assert [%{state: :active}, %{state: :active} = original_b] =
                 fresh_grants([grant, grant_b])

        {:ok, _} = remove_scope(%{root: root.id}, manager)
        assert [%{state: :revoked}] = fresh_grants([manager])
        before = fresh(fn -> P805.account!(author.id).security_version end)

        Process.put(AuditSeam, fn
          :studio_e2 -> raise "E2 unavailable"
          _ -> :ok
        end)

        assert {:error, _} = Studio.revoke(rc, revoke, grant, a)
        Process.delete(AuditSeam)
        assert [] == fresh(fn -> obligations(grant) end)
        assert :active == fresh(fn -> grant!(grant).state end)
        assert {:ok, ^grant} = Studio.revoke(rc, revoke, grant, a)
        assert [%{state: :revoked}, ^original_b] = fresh_grants([grant, grant_b])
        assert [%{state: :open}] = fresh(fn -> obligations(grant) end)
        assert [] == fresh(fn -> obligations(grant_b) end)

        assert nil ==
                 fresh(fn ->
                   Ash.get!(Identity.Session, access.session_id, authorize?: false).step_up_at
                 end)

        assert {:error, :forbidden} = Programmes.read_assigned(access, a)
        assert {:error, :forbidden} = Programmes.read_assigned(access, b)
        assert {:ok, :ok} = elevate(author, :studio_authoring)
        assert {:ok, ^grant} = Studio.revoke(rc, revoke, grant, a)
        assert {:error, :forbidden} = Studio.revoke(rc, revoke, grant, b)
        assert {:error, :forbidden} = Studio.revoke(credentials, manager, grant, a)

        assert {:error, :forbidden} =
                 Programmes.rename(access, a, %{working_name: "First"}, request)

        assert before + 1 == fresh(fn -> P805.account!(author.id).security_version end)
        assert {:ok, [%{id: ^b}]} = Programmes.list_assigned(access)
        assert {:ok, %{id: ^b}} = Programmes.read_assigned(access, b)

        assert {:ok, %{working_name: "Second"}} =
                 Programmes.rename(access, b, %{working_name: "Second"}, Ecto.UUID.generate())

        assert {:ok, %{id: ^a, working_name: "First"}} = state(%{id: a})
        assert {:ok, %{id: ^b, working_name: "Second"}} = state(%{id: b})
        assert [%{state: :revoked}, ^original_b] = fresh_grants([grant, grant_b])
        assert [%{outcome: :succeeded, actor_id: author_id}] = events(b, :rename)
        assert author_id == author.id
        assert [%{outcome: :succeeded}, %{outcome: :denied}] = events(a, :rename)

        assert :studio_authoring ==
                 fresh(fn ->
                   Ash.get!(Identity.Session, access.session_id, authorize?: false).step_up_purpose
                 end)
      end)
    end
  end
end
