if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.HeldRightTest do
    use ExUnit.Case, async: false
    alias NewYou.{Commerce, Entitlements, Identity}
    alias NewYou.Commerce.{PaymentConsequence, SyntheticCorrection, SyntheticCorrections}
    alias NewYou.Entitlements.PlanRight
    alias NewYou.FP004Lab.{HeldRight, OrderedRace, Protocol}
    alias NewYou.Privacy.SyntheticSuppression
    alias NewYou.Proof.{P805, PlanPaymentObservation}

    require Ash.Query

    test "qualified original is pending, held, then closed without affecting a sibling" do
      P805.with_credential_fixture(fn ->
        payer = session()
        foreign = session()
        assert {:error, :unavailable} = HeldRight.observe(payer.credentials, Ecto.UUID.generate())
        purchase = accept(payer)
        original = observation(purchase)
        assert {:ok, payment} = Commerce.apply_payment_observation(original)
        assert {:ok, [grant]} = Commerce.open_plan_payment_consequences(purchase.id)
        assert {:error, :unavailable} = HeldRight.observe(foreign.credentials, grant)
        assert {:ok, :pending} = HeldRight.observe(payer.credentials, grant)
        # The worker exits after both owner commits. Neither reply reaches its caller.
        assert :lost =
                 Task.async(fn ->
                   Ecto.Adapters.SQL.Sandbox.unboxed_run(NewYou.Repo, fn ->
                     {:ok, %PlanRight{}} = Commerce.deliver_plan_payment_consequence(grant)
                     :lost
                   end)
                 end)
                 |> Task.await()

        assert {:ok, [right]} = Entitlements.plan_rights(payer.credentials)
        assert {:ok, :held} = HeldRight.observe(payer.credentials, grant)

        assert %PlanRight{state: :held_unconsumed} =
                 Ash.get!(PlanRight, right.id, authorize?: false)

        assert %PaymentConsequence{fulfilled_at: acknowledged} =
                 Ash.get!(PaymentConsequence, grant, authorize?: false)

        assert acknowledged
        assert right.purchase_id == purchase.id
        assert right.payment_id == payment.id
        assert right.recipient_id == payer.account_id
        assert right.component == :plan
        assert right.granted_at
        assert {:ok, same_payment} = Commerce.apply_payment_observation(original)
        assert same_payment.id == payment.id
        assert {:ok, replay} = Commerce.deliver_plan_payment_consequence(grant)
        assert identity(replay) == identity(right)
        assert replay.state == :held_unconsumed
        assert Ash.get!(PaymentConsequence, grant, authorize?: false).fulfilled_at == acknowledged

        sibling_purchase = accept(payer)
        assert {:ok, _} = Commerce.apply_payment_observation(observation(sibling_purchase))

        assert {:ok, [sibling_grant]} =
                 Commerce.open_plan_payment_consequences(sibling_purchase.id)

        assert {:ok, sibling} = Commerce.deliver_plan_payment_consequence(sibling_grant)

        correction = correction(original, purchase)
        assert {:ok, %{id: effect}} = SyntheticCorrections.observe_correction(correction)
        assert {:ok, %{acknowledged_at: corrected_at}} = SyntheticCorrections.deliver(effect)
        assert corrected_at
        # The same probe used below sees even acknowledged corrections, on the exact source only.
        assert [^effect] = purchase_correction_ids(purchase.id)
        assert [] = purchase_correction_ids(sibling_purchase.id)
        assert {:ok, :closed} = HeldRight.observe(payer.credentials, grant)
        assert {:ok, :held} = HeldRight.observe(payer.credentials, sibling_grant)
        assert %PlanRight{state: :ended} = Ash.get!(PlanRight, right.id, authorize?: false)
        assert {:ok, visible} = Entitlements.plan_rights(payer.credentials)
        assert Enum.map(visible, & &1.id) == [sibling.id]
        assert {:ok, %{id: payment_id}} = Commerce.apply_payment_observation(original)
        assert payment_id == payment.id
        assert {:ok, _} = Commerce.deliver_plan_payment_consequence(grant)
        assert {:ok, %{acknowledged_at: ^corrected_at}} = SyntheticCorrections.deliver(effect)
        assert {:ok, :closed} = HeldRight.observe(payer.credentials, grant)
        stored = Ash.get!(PlanRight, right.id, authorize?: false)
        assert stored.state == :ended
        assert identity(stored) == identity(right)
        assert {:ok, [remaining]} = Entitlements.plan_rights(payer.credentials)
        assert identity(remaining) == identity(sibling)
        assert Ash.get!(PaymentConsequence, grant, authorize?: false).fulfilled_at == acknowledged
        assert {:error, :unavailable} = HeldRight.observe(foreign.credentials, grant)
      end)
    end

    test "repeating closed protocol outcomes or losing context does not change the original held right" do
      :ok = Protocol.Fixture.migrate()

      P805.with_credential_fixture(fn ->
        payer = session()
        purchase = accept(payer)
        assert {:ok, _} = Commerce.apply_payment_observation(observation(purchase))
        assert {:ok, [grant]} = Commerce.open_plan_payment_consequences(purchase.id)
        assert {:ok, right} = Commerce.deliver_plan_payment_consequence(grant)

        # The protocol is an abstract fixture, not a clinical or participant-bound decision.
        # Roll its fixed scope back so another test can use the same synthetic identity.
        completed = make_ref()

        assert {:error, _} =
                 Ash.transact(Protocol.Scope, fn ->
                   :ok = Protocol.setup(:scope_a, :owner_a)

                   :ok =
                     Protocol.approve(
                       :scope_a,
                       :owner_a,
                       1,
                       DateTime.add(DateTime.utc_now(), 86_400)
                     )

                   :ok = Protocol.activate(:scope_a, :owner_a, 1)
                   repeat_protocol_outcomes(payer, grant, right)
                   send(self(), completed)
                   {:error, :discard_protocol_fixture}
                 end)

        assert_received ^completed
        assert_unchanged_right(payer, grant, right)
        assert {:ok, []} = SyntheticCorrections.open_consequences(purchase.id)
      end)
    end

    test "temporary suspension is not evidence of closure; restoration shows the same original right" do
      P805.with_credential_fixture(fn ->
        payer = session()
        purchase = accept(payer)
        assert {:ok, _} = Commerce.apply_payment_observation(observation(purchase))
        assert {:ok, [grant]} = Commerce.open_plan_payment_consequences(purchase.id)
        assert {:ok, right} = Commerce.deliver_plan_payment_consequence(grant)
        assert {:ok, :held} = HeldRight.observe(payer.credentials, grant)

        suspended = Ash.update!(right, %{}, action: :suspend_component, authorize?: false)
        assert suspended.state == :suspended
        assert {:error, :unavailable} = HeldRight.observe(payer.credentials, grant)

        restored = Ash.update!(suspended, %{}, action: :restore_component, authorize?: false)
        assert identity(restored) == identity(right)
        assert {:ok, :held} = HeldRight.observe(payer.credentials, grant)
      end)
    end

    test "correction closes an undelivered qualified grant and legacy grants are unavailable" do
      P805.with_credential_fixture(fn ->
        payer = session()
        purchase = accept(payer)
        original = observation(purchase)
        assert {:ok, _} = Commerce.apply_payment_observation(original)
        assert {:ok, [grant]} = Commerce.open_plan_payment_consequences(purchase.id)
        assert {:ok, :pending} = HeldRight.observe(payer.credentials, grant)

        correction = correction(original, purchase)
        assert {:ok, %{id: effect}} = SyntheticCorrections.observe_correction(correction)
        assert {:ok, :closed} = HeldRight.observe(payer.credentials, grant)
        assert {:ok, :withheld} = Commerce.deliver_plan_payment_consequence(grant)
        assert {:ok, _} = SyntheticCorrections.deliver(effect)
        assert {:ok, :closed} = HeldRight.observe(payer.credentials, grant)
        assert {:ok, []} = Entitlements.plan_rights(payer.credentials)
        assert {:error, :unavailable} = HeldRight.observe(%{}, grant)

        legacy = accept(payer)

        evidence =
          PlanPaymentObservation.produce(%{
            attempt_id: legacy.attempt_id,
            purchase_id: legacy.id,
            amount_minor: 39_900,
            currency: "ZAR",
            environment: :test,
            integration: :synthetic,
            status: :succeeded
          })

        assert {:ok, _} = Commerce.apply_payment_observation(evidence)
        assert {:ok, [legacy_grant]} = Commerce.open_plan_payment_consequences(legacy.id)
        assert {:error, :unavailable} = HeldRight.observe(payer.credentials, legacy_grant)
      end)
    end

    test "suppression hides both a pending grant and the retained right" do
      P805.with_credential_fixture(fn ->
        payer = session()

        [grant, pending] =
          for _ <- 1..2 do
            purchase = accept(payer)
            assert {:ok, _} = Commerce.apply_payment_observation(observation(purchase))
            assert {:ok, [id]} = Commerce.open_plan_payment_consequences(purchase.id)
            id
          end

        assert {:ok, right} = Commerce.deliver_plan_payment_consequence(grant)
        assert {:ok, :held} = HeldRight.observe(payer.credentials, grant)
        assert {:ok, :pending} = HeldRight.observe(payer.credentials, pending)

        deletion =
          PlanPaymentObservation.produce(%{
            scope: :completed_deletion,
            subject_id: payer.account_id
          })

        assert :ok = SyntheticSuppression.suppress(deletion)

        for id <- [grant, pending],
            do: assert({:error, :unavailable} = HeldRight.observe(payer.credentials, id))

        assert Ash.get!(PlanRight, right.id, authorize?: false).state == :held_unconsumed
      end)
    end

    test "a waiting observer cannot hold the recipient lock needed by the source owner" do
      P805.with_credential_fixture(fn ->
        payer = session()
        purchase = accept(payer)
        assert {:ok, _} = Commerce.apply_payment_observation(observation(purchase))
        assert {:ok, [grant]} = Commerce.open_plan_payment_consequences(purchase.id)

        # Follow the two owner calls in SyntheticRights.grant_p1, stopping after the
        # purchase lock until the observer is confirmed to be waiting on it.
        assert {{:ok, :allowed}, {:ok, :pending}} =
                 OrderedRace.run(
                   PlanRight,
                   fn -> SyntheticCorrections.locked_p1_grant_scope(grant) end,
                   fn -> HeldRight.observe(payer.credentials, grant) end,
                   fn {:ok, {:qualified, scope}} ->
                     Identity.locked_fixture_recipient(scope.recipient_id)
                   end
                 )
      end)
    end

    test "an exact purchase replay can finish while its recipient lock delays observation" do
      P805.with_credential_fixture(fn ->
        payer = session()
        purchase = accept(payer)
        assert {:ok, _} = Commerce.apply_payment_observation(observation(purchase))
        assert {:ok, [grant]} = Commerce.open_plan_payment_consequences(purchase.id)
        assert {:ok, _} = Commerce.deliver_plan_payment_consequence(grant)
        original = purchase.id

        request = %{operation_id: purchase.operation_id, price_version: purchase.price_version}

        assert {{:ok, %{id: ^original}}, {:ok, :held}} =
                 OrderedRace.run(
                   PlanRight,
                   fn -> Identity.authorize_canonical_session(payer.credentials) end,
                   fn -> HeldRight.observe(payer.credentials, grant) end,
                   fn {:ok, _} -> Commerce.accept_plan_purchase(payer.credentials, request) end
                 )
      end)
    end

    test "the source fence is current in both orders even while correction delivery is stopped" do
      P805.with_credential_fixture(fn ->
        payer = session()

        for correction_first <- [true, false] do
          purchase = accept(payer)
          original = observation(purchase)
          assert {:ok, _} = Commerce.apply_payment_observation(original)
          assert {:ok, [grant]} = Commerce.open_plan_payment_consequences(purchase.id)
          assert {:ok, right} = Commerce.deliver_plan_payment_consequence(grant)

          close = fn ->
            SyntheticCorrections.observe_correction(correction(original, purchase))
          end

          read = fn -> HeldRight.observe(payer.credentials, grant) end

          if correction_first do
            assert {{:ok, _}, {:ok, :closed}} = OrderedRace.run(PlanRight, close, read)
          else
            assert {{:ok, :held}, {:ok, _}} = OrderedRace.run(PlanRight, read, close)
          end

          assert {:ok, [pending]} = SyntheticCorrections.open_consequences(purchase.id)
          assert Ash.get!(PlanRight, right.id, authorize?: false).state == :held_unconsumed
          assert {:ok, :closed} = read.()
          assert {:ok, _} = Commerce.deliver_plan_payment_consequence(grant)
          assert Ash.get!(PlanRight, right.id, authorize?: false).state == :ended
          assert {:ok, _} = SyntheticCorrections.deliver(pending)
          assert {:ok, :closed} = read.()
        end
      end)
    end

    defp repeat_protocol_outcomes(payer, grant, right) do
      last =
        Enum.reduce([:a, :b, :c, :d], nil, fn fixture_case, previous ->
          assert {:ok, decision} =
                   Protocol.evaluate(
                     :scope_a,
                     :owner_a,
                     1,
                     fixture_case,
                     :not_requested,
                     previous
                   )

          assert_unchanged_right(payer, grant, right)

          assert {:ok, ^decision} =
                   Protocol.evaluate(
                     :scope_a,
                     :owner_a,
                     1,
                     fixture_case,
                     :not_requested,
                     previous
                   )

          assert_unchanged_right(payer, grant, right)
          decision.id
        end)

      assert {:error, :unavailable} =
               Protocol.evaluate(:scope_a, :owner_a, 1, :a, :unavailable, last)

      assert_unchanged_right(payer, grant, right)
    end

    defp assert_unchanged_right(payer, grant, right) do
      assert {:ok, :held} = HeldRight.observe(payer.credentials, grant)
      assert {:ok, [retained]} = Entitlements.plan_rights(payer.credentials)
      assert identity(retained) == identity(right)
      assert retained.state == :held_unconsumed
      assert right.component == :plan
      # Inspect this plan-only purchase before rollback can erase a spurious correction.
      assert [] = purchase_correction_ids(right.purchase_id)
    end

    defp purchase_correction_ids(id) do
      SyntheticCorrection
      |> Ash.Query.filter(source_id == ^id)
      |> Ash.read!(authorize?: false)
      |> Enum.map(& &1.id)
    end

    defp identity(right),
      do:
        Map.take(right, [:id, :component, :purchase_id, :payment_id, :recipient_id, :granted_at])

    defp correction(original, purchase) do
      original.fields
      |> Map.merge(%{
        scope: :correction,
        status: :final,
        receipt_id: Ecto.UUID.generate(),
        source_id: purchase.id,
        operation_id: purchase.operation_id,
        component: :plan,
        reason: :unused_component
      })
      |> PlanPaymentObservation.produce()
    end

    defp session do
      request = P805.request()
      {:ok, registration} = Identity.register(request)
      {:ok, :verified} = Identity.verify_email(registration.verification_proof)
      {:ok, credentials} = Identity.authenticate_password(request.email, request.password)
      %{account_id: registration.account_id, credentials: credentials}
    end

    defp accept(payer) do
      :ok = SyntheticSuppression.register(payer.credentials)
      operation = Ecto.UUID.generate()
      P805.track_operation(operation)

      {:ok, purchase} =
        Commerce.accept_plan_purchase(payer.credentials, %{
          operation_id: operation,
          price_version: "synthetic-plan-v1"
        })

      purchase
    end

    defp observation(purchase) do
      PlanPaymentObservation.produce(%{
        attempt_id: purchase.attempt_id,
        purchase_id: purchase.id,
        amount_minor: 39_900,
        currency: "ZAR",
        environment: :test,
        integration: :synthetic,
        status: :succeeded,
        collection_id: Ecto.UUID.generate(),
        receipt_id: Ecto.UUID.generate(),
        payer_id: purchase.payer_id,
        recipient_id: purchase.recipient_id,
        price_version: purchase.price_version
      })
    end
  end
end
