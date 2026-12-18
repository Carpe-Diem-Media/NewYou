if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.AuditObligationTest do
    use ExUnit.Case, async: false
    alias Ecto.Adapters.SQL.Sandbox
    alias NewYou.{FP004Lab.Protocol, Repo}

    setup_all do
      :ok = NewYou.FP004Lab.Fixture.migrate()
      :ok = Protocol.Fixture.migrate()
    end

    setup do
      :ok = Sandbox.checkout(Repo)
      :ok = Protocol.setup(:scope_a, :owner_a)
      :ok = Protocol.approve(:scope_a, :owner_a, 1, DateTime.add(DateTime.utc_now(), 3600))
      :ok = Protocol.activate(:scope_a, :owner_a, 1)
      :ok
    end

    test "a restored obligation that contradicts an active version cannot manufacture evidence" do
      assert {:ok, _} =
               Ash.create(Protocol.Obligation, %{scope: :scope_a, version: 1, event: :withdrawn},
                 action: :establish,
                 authorize?: false
               )

      assert {:error, :mismatch} = Protocol.Audit.reconcile(:scope_a, 1)
      assert {:ok, %{state: :pending}} = Protocol.Audit.obligation(:scope_a, 1)
      assert {:ok, _} = Protocol.evaluate(:scope_a, :owner_a, 1, :a, :not_requested)
    end

    test "withdrawal commits a durable obligation which reconciles without replay" do
      assert :ok = Protocol.withdraw(:scope_a, :owner_a, 1)
      assert {:ok, obligation} = Protocol.Audit.obligation(:scope_a, 1)
      assert obligation.state == :pending
      assert {:ok, evidence} = Protocol.Audit.reconcile(:scope_a, 1)
      assert {:ok, replay} = Protocol.Audit.reconcile(:scope_a, 1)
      assert replay.id == evidence.id
      assert {:error, :denied} = Protocol.withdraw(:scope_a, :owner_a, 1)
      assert {:error, :mismatch} = Protocol.Audit.reconcile(:scope_a, 2)
    end

    test "a later withdrawal preserves the earlier pending obligation" do
      assert :ok = Protocol.withdraw(:scope_a, :owner_a, 1)
      assert :ok = Protocol.approve(:scope_a, :owner_a, 2, DateTime.add(DateTime.utc_now(), 3600))
      assert :ok = Protocol.activate(:scope_a, :owner_a, 2)
      assert :ok = Protocol.withdraw(:scope_a, :owner_a, 2)
      assert {:ok, second} = Protocol.Audit.reconcile(:scope_a, 2)
      assert {:ok, first} = Protocol.Audit.reconcile(:scope_a, 1)
      refute first.obligation_id == second.obligation_id
    end

    test "failed materialization leaves the withdrawal and obligation in place" do
      assert :ok = Protocol.withdraw(:scope_a, :owner_a, 1)
      assert {:ok, obligation} = Protocol.Audit.obligation(:scope_a, 1)

      assert {:ok, conflict} =
               Ash.create(Protocol.Evidence, %{obligation_id: obligation.id, event: :conflict},
                 action: :materialize,
                 authorize?: false
               )

      assert {:error, :mismatch} = Protocol.Audit.reconcile(:scope_a, 1)
      assert {:ok, %{state: :pending}} = Protocol.Audit.obligation(:scope_a, 1)
      assert :ok = Ash.destroy(conflict, action: :remove_fixture, authorize?: false)
      assert {:ok, %{event: :withdrawn}} = Protocol.Audit.reconcile(:scope_a, 1)
      assert {:error, :denied} = Protocol.evaluate(:scope_a, :owner_a, 1, :a, :not_requested)
    end

    test "fulfilled without evidence is reported as a mismatch without replay" do
      assert :ok = Protocol.withdraw(:scope_a, :owner_a, 1)
      assert {:ok, evidence} = Protocol.Audit.reconcile(:scope_a, 1)
      assert :ok = Ash.destroy(evidence, action: :remove_fixture, authorize?: false)
      assert {:error, :mismatch} = Protocol.Audit.reconcile(:scope_a, 1)
      assert {:error, :denied} = Protocol.evaluate(:scope_a, :owner_a, 1, :a, :not_requested)
    end

    test "a conflicting pre-existing obligation rolls withdrawal back" do
      assert {:ok, _} =
               Ash.create(Protocol.Obligation, %{scope: :scope_a, version: 1, event: :conflict},
                 action: :establish,
                 authorize?: false
               )

      assert {:error, :denied} = Protocol.withdraw(:scope_a, :owner_a, 1)
      assert {:ok, _} = Protocol.evaluate(:scope_a, :owner_a, 1, :a, :not_requested)
    end
  end
end
