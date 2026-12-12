if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.ProtocolTest do
    use ExUnit.Case, async: false
    alias Ecto.Adapters.SQL.Sandbox
    alias NewYou.{FP004Lab.Protocol, Repo}

    setup_all do
      :ok = NewYou.FP004Lab.Fixture.migrate()
      Protocol.Fixture.migrate()
    end

    setup do
      :ok = Sandbox.checkout(Repo)
      assert :ok = Protocol.setup(:scope_a, :owner_a)
      %{expires: DateTime.add(DateTime.utc_now(), 3600)}
    end

    test "closed oracle, convergence and current basis", %{expires: expires} do
      assert :ok = Protocol.approve(:scope_a, :owner_a, 1, expires)
      assert :ok = Protocol.activate(:scope_a, :owner_a, 1)

      cases = [
        a: :eligible_automated,
        b: :general_wellness_only,
        c: :professional_review_required,
        d: :insufficient_information
      ]

      Enum.reduce(cases, nil, fn {input, expected}, previous ->
        assert {:ok, decision} =
                 Protocol.evaluate(:scope_a, :owner_a, 1, input, :not_requested, previous)

        assert decision.outcome == expected

        assert {:ok, replay} =
                 Protocol.evaluate(:scope_a, :owner_a, 1, input, :not_requested, previous)

        assert replay.id == decision.id
        decision.id
      end)

      assert {:error, :denied} = Protocol.evaluate(:scope_a, :owner_a, 1, :a, :not_requested)
      assert {:ok, decisions} = Protocol.history(:scope_a, :owner_a)
      assert length(decisions) == 4
      last = Enum.find(decisions, &(&1.fixture_case == :d))

      assert {:error, :denied} =
               Protocol.evaluate(:scope_a, :owner_a, 1, :a, :not_requested, last.id)

      assert {:ok, ^last} = Protocol.evaluate(:scope_a, :owner_a, 1, :d, :not_requested)
      assert :ok = Protocol.withdraw(:scope_a, :owner_a, 1)

      assert {:error, :denied} =
               Protocol.evaluate(:scope_a, :owner_a, 1, :d, :not_requested, last.id)

      assert {:ok, history} = Protocol.history(:scope_a, :owner_a)
      assert MapSet.new(history) == MapSet.new(decisions)
    end

    test "authority, context, replacement and terminal withdrawal", %{expires: expires} do
      assert {:error, :denied} = Protocol.approve(:scope_a, :owner_b, 1, expires)
      assert :ok = Protocol.approve(:scope_a, :owner_a, 1, expires)
      assert :ok = Protocol.activate(:scope_a, :owner_a, 1)
      assert {:error, :missing_context} = Protocol.evaluate(:scope_a, :owner_a, 1, :a, :missing)
      assert {:error, :unavailable} = Protocol.evaluate(:scope_a, :owner_a, 1, :a, :unavailable)
      assert {:error, :denied} = Protocol.evaluate(:scope_a, :owner_a, 1, :a, :available)
      assert {:ok, []} = Protocol.history(:scope_a, :owner_a)
      assert {:ok, d} = Protocol.evaluate(:scope_a, :owner_a, 1, :a, :not_requested)
      assert {:error, :denied} = Protocol.current_locked(:scope_a, :owner_a, 1, d.id)

      assert {:ok, :ok} =
               Ash.transact(Protocol.Scope, fn ->
                 assert {:ok, ^d} = Protocol.current_locked(:scope_a, :owner_a, 1, d.id)
                 :ok
               end)

      assert :ok = Protocol.approve(:scope_a, :owner_a, 2, expires)
      assert :ok = Protocol.activate(:scope_a, :owner_a, 2)

      assert {:ok, :ok} =
               Ash.transact(Protocol.Scope, fn ->
                 assert {:error, :denied} = Protocol.current_locked(:scope_a, :owner_a, 1, d.id)
                 :ok
               end)

      assert :ok = Protocol.withdraw(:scope_a, :owner_a, 2)
      assert {:error, :denied} = Protocol.activate(:scope_a, :owner_a, 1)
      assert {:error, :denied} = Protocol.activate(:scope_a, :owner_a, 2)
      assert {:ok, [_]} = Protocol.history(:scope_a, :owner_a)
    end

    test "a historical label cannot itself authorize a simulated owner effect", %{
      expires: expires
    } do
      c = NewYou.FP004Lab.Fixture.subject()
      assert {:ok, _} = NewYou.FP004Lab.write(c.subject, c.credentials, c.input)

      assert :ok = Protocol.approve(:scope_a, :owner_a, 1, expires)
      assert :ok = Protocol.activate(:scope_a, :owner_a, 1)
      assert {:ok, d} = Protocol.evaluate(:scope_a, :owner_a, 1, :b, :not_requested)

      assert {:error, :denied} =
               Protocol.prepare_fixture(c.subject, c.credentials, :scope_a, :owner_a, 1, d.id)
    end

    test "scope, expiry and direct resource policies deny use", %{expires: expires} do
      assert :ok = Protocol.setup(:scope_b, :owner_b)
      assert :ok = Protocol.approve(:scope_a, :owner_a, 1, expires)
      assert :ok = Protocol.activate(:scope_a, :owner_a, 1)
      assert {:error, :denied} = Protocol.evaluate(:scope_a, :owner_b, 1, :a, :not_requested)
      assert {:error, :denied} = Protocol.evaluate(:scope_b, :owner_b, 1, :a, :not_requested)

      assert {:error, :denied} =
               Protocol.evaluate(:scope_a, :owner_a, 1, :unknown, :not_requested)

      assert {:ok, []} = Ash.read(Protocol.Decision, authorize?: true)

      assert {:error, _} =
               Ash.create(
                 Protocol.Decision,
                 %{
                   scope: :scope_a,
                   version: 1,
                   fixture_case: :a,
                   context: :not_requested,
                   outcome: :eligible_automated
                 },
                 action: :evaluate,
                 authorize?: true
               )

      assert {:ok, []} = Protocol.history(:scope_a, :owner_a)

      assert :ok = Protocol.approve(:scope_b, :owner_b, 1, expires)
      assert :ok = Protocol.activate(:scope_b, :owner_b, 1)
      assert {:ok, decision} = Protocol.evaluate(:scope_b, :owner_b, 1, :a, :not_requested)

      for resource <- [Protocol.Version, Protocol.Decision] do
        refute Enum.any?(Ash.Resource.Info.actions(resource), &(&1.type in [:update, :destroy]))
      end

      assert :ok = Protocol.advance_clock(:scope_b, :owner_b, expires)

      assert {:error, :denied} =
               Protocol.evaluate(:scope_b, :owner_b, 1, :b, :not_requested, decision.id)

      assert {:ok, :ok} =
               Ash.transact(Protocol.Scope, fn ->
                 assert {:error, :denied} =
                          Protocol.current_locked(:scope_b, :owner_b, 1, decision.id)

                 :ok
               end)

      assert {:ok, [_]} = Protocol.history(:scope_b, :owner_b)
    end
  end
end
