if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.MinObservationTest do
    use ExUnit.Case, async: false

    alias Ecto.Adapters.SQL.Sandbox
    alias NewYou.{FP004Lab, Repo}
    alias NewYou.FP004Lab.{Fixture, MinObservation, Protocol}

    setup_all do
      :ok = Fixture.migrate()
      :ok = Protocol.Fixture.migrate()

      Sandbox.unboxed_run(Repo, fn ->
        expiry = DateTime.add(DateTime.utc_now(), 3600)

        bindings =
          for {scope, owner} <- [
                scope_min_obs: :owner_min_obs,
                scope_min_obs_rotate: :owner_min_obs_rotate
              ],
              into: %{} do
            assert :ok = Protocol.setup(scope, owner)
            assert :ok = Protocol.approve(scope, owner, 1, expiry)
            assert :ok = Protocol.activate(scope, owner, 1)
            assert {:ok, decision} = Protocol.evaluate(scope, owner, 1, :a, :not_requested)
            {scope, {scope, owner, 1, decision.id}}
          end

        {:ok, bindings: bindings}
      end)
    end

    setup do
      # Use distinct committed fixture operations so the inherited transaction-
      # local protocol lock-order marker is cleared at each actual commit.
      :ok = Sandbox.checkout(Repo, sandbox: false)
      c = Fixture.subject()
      assert {:ok, _} = FP004Lab.write(c.subject, c.credentials, c.input)
      c
    end

    test "fresh admission and read expose only a lab proof status", c do
      assert {:ok, receipt} =
               MinObservation.capture(c.subject, c.credentials, c.bindings.scope_min_obs)

      assert :current_fixture = receipt.(c.subject, c.credentials)
    end

    test "a fixture observation can recheck only the participant for whom it was captured", c do
      other = Fixture.subject()
      assert {:ok, _} = FP004Lab.write(other.subject, other.credentials, other.input)

      assert {:ok, receipt} =
               MinObservation.capture(c.subject, c.credentials, c.bindings.scope_min_obs)

      assert {:error, :unavailable} = receipt.(other.subject, other.credentials)
      assert :current_fixture = receipt.(c.subject, c.credentials)
    end

    test "stale-first admission still denies after suppression without a newer receipt", c do
      assert {:ok, receipt} =
               MinObservation.capture(c.subject, c.credentials, c.bindings.scope_min_obs)

      assert :ok = FP004Lab.suppress(c.subject, c.owner)
      assert {:error, :unavailable} = receipt.(c.subject, c.credentials)

      assert {:error, :unavailable} =
               MinObservation.capture(c.subject, c.credentials, c.bindings.scope_min_obs)
    end

    test "deletion denies re-exposure before any refresh", c do
      assert {:ok, receipt} =
               MinObservation.capture(c.subject, c.credentials, c.bindings.scope_min_obs)

      assert :current_fixture = receipt.(c.subject, c.credentials)
      assert {:ok, _} = FP004Lab.request_deletion(c.subject, c.owner, Ecto.UUID.generate(), true)
      assert {:error, :unavailable} = receipt.(c.subject, c.credentials)
    end

    test "a changed source invalidates a receipt even at the same privacy generation", c do
      assert {:ok, old} =
               MinObservation.capture(c.subject, c.credentials, c.bindings.scope_min_obs)

      input = %{c.input | operation_id: Ecto.UUID.generate(), value: "synthetic-b"}
      assert {:ok, _} = FP004Lab.write(c.subject, c.credentials, input)

      assert {:ok, current} =
               MinObservation.capture(c.subject, c.credentials, c.bindings.scope_min_obs)

      assert {:error, :unavailable} = old.(c.subject, c.credentials)
      assert :current_fixture = current.(c.subject, c.credentials)
      assert {:error, :unavailable} = old.(c.subject, c.credentials)
    end

    test "disposing a later event cannot make a stale observation current again", c do
      assert {:ok, before} = FP004Lab.history(c.subject, c.credentials)

      assert {:ok, old} =
               MinObservation.capture(c.subject, c.credentials, c.bindings.scope_min_obs)

      assert {:ok, event} =
               FP004Lab.write(c.subject, c.credentials, %{
                 c.input
                 | operation_id: Ecto.UUID.generate()
               })

      assert {:ok, 1} =
               FP004Lab.set_policy(c.subject, c.owner, event.id, :remove, :fixture_basis, nil, 0)

      assert :ok = FP004Lab.dispose(c.subject, c.owner, event.id, 1)
      assert {:ok, ^before} = FP004Lab.history(c.subject, c.credentials)
      assert {:error, :unavailable} = old.(c.subject, c.credentials)

      assert {:ok, current} =
               MinObservation.capture(c.subject, c.credentials, c.bindings.scope_min_obs)

      assert :current_fixture = current.(c.subject, c.credentials)
    end

    test "protocol replacement also fences exposure without a refresh", c do
      assert {:ok, receipt} =
               MinObservation.capture(c.subject, c.credentials, c.bindings.scope_min_obs_rotate)

      assert :ok =
               Protocol.approve(
                 :scope_min_obs_rotate,
                 :owner_min_obs_rotate,
                 2,
                 DateTime.add(DateTime.utc_now(), 3600)
               )

      assert :ok = Protocol.activate(:scope_min_obs_rotate, :owner_min_obs_rotate, 2)

      assert {:error, :unavailable} = receipt.(c.subject, c.credentials)
    end
  end
end
