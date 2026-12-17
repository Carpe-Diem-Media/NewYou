if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.DeletionTest do
    use ExUnit.Case, async: false
    alias Ecto.Adapters.SQL.Sandbox
    alias NewYou.{FP004Lab, Repo}
    alias NewYou.FP004Lab.DeletionRequest

    setup_all do
      FP004Lab.Fixture.migrate()
    end

    setup do
      :ok = Sandbox.checkout(Repo)
      FP004Lab.Fixture.subject()
    end

    defp age(request) do
      request = Ash.get!(DeletionRequest, request.id, authorize?: false)

      Ash.update!(request, %{requested_at: DateTime.add(DateTime.utc_now(), -15, :day)},
        action: :age_fixture,
        authorize?: false
      )
    end

    test "empty owner inventory must be confirmed for this request", c do
      id = Ecto.UUID.generate()
      {:ok, request} = FP004Lab.request_deletion(c.subject, c.owner, id, true)
      age(request)
      assert {:ok, :pending} = FP004Lab.execute_deletion(c.subject, c.owner, id)
      assert :ok = FP004Lab.confirm_inventory(c.subject, c.owner, id, 1, [])
      assert {:ok, :completed} = FP004Lab.execute_deletion(c.subject, c.owner, id)
    end

    test "invalid owner inventory never changes the confirmed version", c do
      id = Ecto.UUID.generate()
      {:ok, request} = FP004Lab.request_deletion(c.subject, c.owner, id, true)
      age(request)

      for invalid <- [%{}, nil, :unavailable, "", [42], ["bad-id"], [id | :unknown]] do
        assert {:error, :denied} = FP004Lab.confirm_inventory(c.subject, c.owner, id, 1, invalid)
        assert %{confirmed_version: nil} = Ash.get!(DeletionRequest, id, authorize?: false)
      end

      assert {:ok, :pending} = FP004Lab.execute_deletion(c.subject, c.owner, id)
      assert :ok = FP004Lab.confirm_inventory(c.subject, c.owner, id, 1, [])
      assert {:error, :denied} = FP004Lab.confirm_inventory(c.subject, c.owner, id, 1, %{})
      assert %{confirmed_version: 1} = Ash.get!(DeletionRequest, id, authorize?: false)
      assert {:ok, :completed} = FP004Lab.execute_deletion(c.subject, c.owner, id)
    end

    test "a restricted family retains its value-free retraction through deletion", c do
      {:ok, first} = FP004Lab.write(c.subject, c.credentials, c.input)

      withdrawal =
        Map.merge(c.input, %{
          kind: :retraction,
          parent_id: first.id,
          operation_id: Ecto.UUID.generate(),
          value: nil
        })

      {:ok, last} = FP004Lab.write(c.subject, c.credentials, withdrawal)
      purpose = Ecto.UUID.generate()

      {:ok, 1} =
        FP004Lab.set_policy(c.subject, c.owner, first.id, :restricted, :fixture_basis, purpose, 0)

      id = Ecto.UUID.generate()
      {:ok, request} = FP004Lab.request_deletion(c.subject, c.owner, id, true)
      age(request)
      assert :ok = FP004Lab.confirm_inventory(c.subject, c.owner, id, 1, [])
      assert {:ok, :completed} = FP004Lab.execute_deletion(c.subject, c.owner, id)

      assert %{kind: :retraction, value: nil, disposition: :restricted, disposition_version: 1} =
               Ash.get!(FP004Lab.Event, last.id, authorize?: false)

      assert {:error, :denied} = FP004Lab.history(c.subject, c.credentials)
    end

    test "a clock before the request cannot cancel or start deletion", c do
      id = Ecto.UUID.generate()
      {:ok, request} = FP004Lab.request_deletion(c.subject, c.owner, id, true)
      before_request = fn -> DateTime.add(request.requested_at, -1, :microsecond) end

      assert {:error, :denied} =
               FP004Lab.execute_deletion(c.subject, c.owner, id, before_request)

      assert {:error, :denied} =
               FP004Lab.cancel_deletion(c.subject, c.owner, id, true, before_request)

      assert %{state: :requested, cancelled_at: nil, executed_at: nil} =
               Ash.get!(DeletionRequest, id, authorize?: false)

      assert :ok =
               FP004Lab.cancel_deletion(c.subject, c.owner, id, true, fn ->
                 request.requested_at
               end)
    end

    test "a pending deletion cannot be completed with a timestamp before execution", c do
      id = Ecto.UUID.generate()
      {:ok, request} = FP004Lab.request_deletion(c.subject, c.owner, id, true)
      started = DateTime.add(request.requested_at, 14, :day)

      assert {:ok, :pending} =
               FP004Lab.execute_deletion(c.subject, c.owner, id, fn -> started end)

      assert :ok = FP004Lab.confirm_inventory(c.subject, c.owner, id, 1, [])

      assert {:error, :denied} =
               FP004Lab.execute_deletion(c.subject, c.owner, id, fn ->
                 DateTime.add(started, -1, :microsecond)
               end)

      assert %{state: :pending, completed_at: nil, executed_at: ^started} =
               Ash.get!(DeletionRequest, id, authorize?: false)

      assert {:ok, :completed} =
               FP004Lab.execute_deletion(c.subject, c.owner, id, fn -> started end)
    end

    test "the exact cutoff switches from cancellation to execution", c do
      id = Ecto.UUID.generate()
      {:ok, request} = FP004Lab.request_deletion(c.subject, c.owner, id, true)
      cutoff = DateTime.add(request.requested_at, 14, :day)
      before_cutoff = DateTime.add(cutoff, -1, :microsecond)

      assert {:error, :denied} =
               FP004Lab.execute_deletion(c.subject, c.owner, id, fn -> before_cutoff end)

      assert {:error, :denied} =
               FP004Lab.cancel_deletion(c.subject, c.owner, id, true, fn -> cutoff end)

      assert %{state: :requested, cancelled_at: nil, executed_at: nil} =
               Ash.get!(DeletionRequest, id, authorize?: false)

      assert {:ok, :pending} = FP004Lab.execute_deletion(c.subject, c.owner, id, fn -> cutoff end)

      assert %{state: :pending, executed_at: ^cutoff} =
               Ash.get!(DeletionRequest, id, authorize?: false)
    end

    test "a disposed root cannot hide stale policy evidence or an unretired descendant", c do
      {:ok, root} = FP004Lab.write(c.subject, c.credentials, c.input)

      input =
        Map.merge(c.input, %{
          kind: :correction,
          parent_id: root.id,
          operation_id: Ecto.UUID.generate()
        })

      {:ok, child} = FP004Lab.write(c.subject, c.credentials, input)
      {:ok, 1} = FP004Lab.set_policy(c.subject, c.owner, root.id, :remove, :fixture_basis, nil, 0)
      id = Ecto.UUID.generate()
      {:ok, request} = FP004Lab.request_deletion(c.subject, c.owner, id, true)
      age(request)
      assert :ok = FP004Lab.confirm_inventory(c.subject, c.owner, id, 1, [])

      erased = %{
        disposition: :disposed,
        disposition_version: 1,
        value: nil,
        field: nil,
        disposed_at: DateTime.utc_now()
      }

      Ash.update!(root, erased, action: :disposition, authorize?: false)
      assert {:ok, :pending} = FP004Lab.execute_deletion(c.subject, c.owner, id)

      stale =
        Ash.update!(child, %{erased | disposition_version: 0},
          action: :disposition,
          authorize?: false
        )

      assert {:ok, :pending} = FP004Lab.execute_deletion(c.subject, c.owner, id)
      Ash.update!(stale, erased, action: :disposition, authorize?: false)
      assert {:ok, :completed} = FP004Lab.execute_deletion(c.subject, c.owner, id)
    end

    test "request fence, duplicate, cancellation and independent authority", c do
      id = Ecto.UUID.generate()
      assert {:error, :denied} = FP004Lab.request_deletion(c.subject, c.owner, id, false)

      assert {:error, :denied} =
               FP004Lab.request_deletion(c.subject, Ecto.UUID.generate(), id, true)

      assert {:ok, request} = FP004Lab.request_deletion(c.subject, c.owner, id, true)
      assert {:ok, duplicate} = FP004Lab.request_deletion(c.subject, c.owner, id, true)
      assert duplicate.id == request.id and duplicate.requested_at == request.requested_at
      assert {:error, :denied} = FP004Lab.history(c.subject, c.credentials)
      assert {:error, :denied} = FP004Lab.execute_deletion(c.subject, c.owner, id)
      assert :ok = FP004Lab.withdraw(c.subject, c.owner, c.credentials.purpose)
      assert :ok = FP004Lab.cancel_deletion(c.subject, c.owner, id, true)
      assert {:ok, cancelled} = FP004Lab.request_deletion(c.subject, c.owner, id, true)
      assert cancelled.state == :cancelled
      assert {:error, :denied} = FP004Lab.history(c.subject, c.credentials)
    end

    test "closure cannot bypass the request fence and stale review cannot act",
         c do
      assert :ok = FP004Lab.close(c.subject, c.owner)
      assert {:ok, receipt} = FP004Lab.recovery_receipt(c.subject, c.owner, true)
      id = Ecto.UUID.generate()
      assert {:ok, request} = FP004Lab.request_deletion(c.subject, c.owner, id, true)
      assert {:error, :denied} = FP004Lab.recover(c.subject, c.owner, receipt)
      assert :ok = FP004Lab.invalidate_review(c.subject, c.owner)
      assert {:error, :denied} = FP004Lab.cancel_deletion(c.subject, c.owner, id, true)
      age(request)
      assert {:error, :denied} = FP004Lab.execute_deletion(c.subject, c.owner, id)
      assert :ok = FP004Lab.review(c.subject, c.owner)
      assert :ok = FP004Lab.suppress(c.subject, c.owner)
      assert {:error, :denied} = FP004Lab.execute_deletion(c.subject, c.owner, id)
      assert {:error, :denied} = FP004Lab.recovery_receipt(c.subject, c.owner, true)
    end

    test "cancellation preserves prior closure and suppression", c do
      assert :ok = FP004Lab.close(c.subject, c.owner)
      id = Ecto.UUID.generate()
      assert {:ok, _} = FP004Lab.request_deletion(c.subject, c.owner, id, true)
      assert :ok = FP004Lab.suppress(c.subject, c.owner)
      assert :ok = FP004Lab.cancel_deletion(c.subject, c.owner, id, true)
      assert {:error, :denied} = FP004Lab.recovery_receipt(c.subject, c.owner, true)
      assert {:error, :denied} = FP004Lab.history(c.subject, c.credentials)
    end

    test "execution inventories all versions and remains pending until policy, hold and representation resolve",
         c do
      {:ok, first} = FP004Lab.write(c.subject, c.credentials, c.input)

      {:ok, second} =
        FP004Lab.write(
          c.subject,
          c.credentials,
          Map.merge(c.input, %{
            operation_id: Ecto.UUID.generate(),
            kind: :correction,
            parent_id: first.id
          })
        )

      {:ok, other} =
        FP004Lab.write(c.subject, c.credentials, %{c.input | operation_id: Ecto.UUID.generate()})

      {:ok, 1} =
        FP004Lab.set_policy(c.subject, c.owner, first.id, :remove, :fixture_basis, nil, 0)

      {:ok, hold} =
        FP004Lab.place_hold(
          c.subject,
          c.owner,
          first.id,
          :fixture_review,
          Ecto.UUID.generate(),
          DateTime.add(DateTime.utc_now(), 1, :day)
        )

      representation = Ecto.UUID.generate()
      assert :ok = FP004Lab.register_representation(c.subject, c.owner, representation)
      id = Ecto.UUID.generate()
      {:ok, request} = FP004Lab.request_deletion(c.subject, c.owner, id, true)
      assert {:error, :denied} = FP004Lab.dispose(c.subject, c.owner, first.id, 1)
      age(request)
      assert {:error, :denied} = FP004Lab.cancel_deletion(c.subject, c.owner, id, true)
      assert {:ok, :pending} = FP004Lab.execute_deletion(c.subject, c.owner, id)
      assert Ash.get!(NewYou.FP004Lab.Event, first.id, authorize?: false).disposition == :deferred
      assert Ash.get!(NewYou.FP004Lab.Event, other.id, authorize?: false).disposition == :active
      assert :ok = FP004Lab.release_hold(c.subject, c.owner, hold)

      assert {:ok, 1} =
               FP004Lab.set_policy(c.subject, c.owner, other.id, :remove, :fixture_basis, nil, 0)

      assert {:ok, :pending} = FP004Lab.execute_deletion(c.subject, c.owner, id)

      for event <- [first, second, other] do
        assert Ash.get!(NewYou.FP004Lab.Event, event.id, authorize?: false).disposition ==
                 :disposed
      end

      assert {:error, :denied} =
               FP004Lab.ack_representation(
                 c.subject,
                 c.owner,
                 Ecto.UUID.generate(),
                 representation,
                 1
               )

      assert {:error, _} = FP004Lab.confirm_inventory(c.subject, c.owner, id, 1, [])
      assert :ok = FP004Lab.confirm_inventory(c.subject, c.owner, id, 1, [representation])
      assert {:error, _} = FP004Lab.ack_representation(c.subject, c.owner, id, representation, 2)
      assert :ok = FP004Lab.ack_representation(c.subject, c.owner, id, representation, 1)
      assert {:ok, :pending} = FP004Lab.execute_deletion(c.subject, c.owner, id)

      assert :ok =
               FP004Lab.dispose_representation(c.subject, c.owner, id, representation, 1, :failed)

      assert {:ok, :pending} = FP004Lab.execute_deletion(c.subject, c.owner, id)

      assert :ok =
               FP004Lab.dispose_representation(
                 c.subject,
                 c.owner,
                 id,
                 representation,
                 1,
                 :retired
               )

      assert :ok = FP004Lab.invalidate_inventory(c.subject, c.owner, id, 1)
      assert {:error, _} = FP004Lab.ack_representation(c.subject, c.owner, id, representation, 1)
      assert :ok = FP004Lab.confirm_inventory(c.subject, c.owner, id, 2, [representation])
      assert {:ok, :pending} = FP004Lab.execute_deletion(c.subject, c.owner, id)
      assert :ok = FP004Lab.ack_representation(c.subject, c.owner, id, representation, 2)
      assert {:ok, :pending} = FP004Lab.execute_deletion(c.subject, c.owner, id)

      assert :ok =
               FP004Lab.dispose_representation(
                 c.subject,
                 c.owner,
                 id,
                 representation,
                 2,
                 :retired
               )

      assert {:ok, :completed} = FP004Lab.execute_deletion(c.subject, c.owner, id)
      assert {:error, :denied} = FP004Lab.cancel_deletion(c.subject, c.owner, id, true)
      assert {:error, :denied} = FP004Lab.write(c.subject, c.credentials, c.input)

      assert {:error, :denied} =
               FP004Lab.register_representation(c.subject, c.owner, Ecto.UUID.generate())

      assert {:ok, :completed} = FP004Lab.execute_deletion(c.subject, c.owner, id)
    end
  end
end
