# Explicit fresh disposable run: #454's protocol scopes have unique, irreversible
# fixture histories. Never reuse a scope populated by the stand-alone suite.
if System.get_env("FP005_JOINT") == "1" do
  System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

  defmodule FP005Lab.JointJourneyProof do
    use ExUnit.Case, async: false

    alias FP005Lab.{Catalogue, Continuity, Editorial, Journey, Library}
    alias NewYou.{Commerce, Entitlements, FP004Lab, Identity}
    alias NewYou.FP004Lab.{Fixture, HeldRight, Protocol}
    alias NewYou.Privacy.SyntheticSuppression
    alias NewYou.Proof.{P805, PlanPaymentObservation}

    setup_all do
      :ok = Fixture.migrate()
      :ok = Protocol.Fixture.migrate()
      :ok = FP005Lab.ReceiptMigration.migrate()
    end

    test "two concurrent writers lose their replies and recover one initial receipt" do
      Ecto.Adapters.SQL.Sandbox.unboxed_run(NewYou.Repo, fn ->
        binding = {"subject", Ecto.UUID.generate(), "grant", "decision", "plan"}
        record = fn -> FP005Lab.Receipt.record(binding) end

        assert {:reply_lost, :reply_lost} =
                 NewYou.FP004Lab.OrderedRace.lose_replies(FP005Lab.Receipt, record, record)

        assert {:ok, id} = record.()
        assert {:ok, ^id} = record.()
        assert {:error, :conflict} = FP005Lab.Receipt.record(put_elem(binding, 4, "other"))
        assert {:ok, ^id} = record.()
      end)
    end

    test "one paid source crosses the current FP-004 handoff, composition and library" do
      P805.with_credential_fixture(fn ->
        payer = session()
        purchase = accept(payer)
        {:ok, _} = Commerce.apply_payment_observation(observation(purchase))
        {:ok, [grant]} = Commerce.open_plan_payment_consequences(purchase.id)
        {:ok, right} = Commerce.deliver_plan_payment_consequence(grant)
        subject = payer.account_id
        assert right.recipient_id == subject
        assert {:ok, :held} = HeldRight.observe(payer.credentials, grant)
        health = register_health(subject, right.id)
        scope = :scope_impact
        owner = :owner_impact
        expiry = DateTime.add(DateTime.utc_now(), 3600)
        :ok = Protocol.setup(scope, owner)
        :ok = Protocol.approve(scope, owner, 1, expiry)
        :ok = Protocol.activate(scope, owner, 1)
        {:ok, decision} = Protocol.evaluate(scope, owner, 1, :a, :not_requested)
        publication = Editorial.example_state()
        input = Catalogue.example(publication.current)
        context = %{subject: subject, health: health, session: payer.credentials, grant: grant}
        {:ok, request} = Journey.admit(context, decision.id, input)
        {:ok, candidate} = Catalogue.compose(input)
        binding = {subject, right.id, grant, decision.id, candidate.digest}
        available = {:available, binding}
        consequence = {:owner_consequence, binding}

        for bad <- [
              nil,
              {:owner_consequence, put_elem(binding, 0, "foreign")},
              {:owner_consequence, put_elem(binding, 1, "sibling")},
              {:owner_consequence, put_elem(binding, 2, "foreign-grant")},
              {:owner_consequence, put_elem(binding, 3, "foreign-decision")},
              {:owner_consequence, put_elem(binding, 4, "other-plan")}
            ] do
          assert {:error, :denied} = Journey.finish(request, context, input, available, bad)
        end

        assert {:error, :denied} = Journey.finish(request, context, input, nil, consequence)
        changed = put_in(input.composition.preferred, ["recipe-b"])
        assert {:ok, other} = Catalogue.compose(changed)
        refute other.digest == candidate.digest

        assert {:error, :denied} =
                 Journey.finish(request, context, changed, available, consequence)

        {:ok, revoked} =
          Editorial.revoke(publication, input.snapshot.shared, :af, %{
            id: "reviewer",
            role: :reviewer,
            scope: "item"
          })

        withdrawn = %{input | snapshot: revoked.current}

        assert {:error, :denied} =
                 Journey.finish(request, context, withdrawn, available, consequence)

        assert {:error, :denied} =
                 Journey.finish(
                   request,
                   %{context | subject: "foreign"},
                   input,
                   available,
                   consequence
                 )

        assert request.request.binding == binding

        assert {:error, :denied} =
                 Journey.finish(%{request | handoff: nil}, context, input, available, consequence)

        assert {:error, :denied} =
                 Journey.finish(
                   %{
                     request
                     | request: %{request.request | binding: put_elem(binding, 2, "other")}
                   },
                   context,
                   input,
                   available,
                   consequence
                 )

        foreign = put_elem(binding, 3, Ecto.UUID.generate())
        {_, observed} = request.handoff

        forged = %{
          request
          | binding: foreign,
            handoff: {foreign, observed},
            request: %{request.request | binding: foreign}
        }

        assert {:error, :denied} =
                 Journey.finish(
                   forged,
                   context,
                   input,
                   {:available, foreign},
                   {:owner_consequence, foreign}
                 )

        {:ok, done} = Journey.finish(request, context, input, available, consequence)
        assert {:ok, ^done} = Journey.finish(done, context, input, available, consequence)
        # Rebuild from the same evidence after losing the response.
        {:ok, rebuilt} = Journey.admit(context, decision.id, input)
        assert {:ok, recovered} = Journey.finish(rebuilt, context, input, available, consequence)
        assert recovered.delivery.receipt_id == done.delivery.receipt_id
        {:ok, rival} = Journey.admit(context, decision.id, changed)

        assert {:error, :denied} =
                 Journey.finish(
                   rival,
                   context,
                   changed,
                   {:available, rival.binding},
                   {:owner_consequence, rival.binding}
                 )

        assert {:ok, ^done} = Journey.finish(request, context, input, available, consequence)
        assert {:first, {:success, ^binding, _, _, _, _}} = done.request.success
        assert done.request.status == :fulfilled
        delivery = done.delivery
        assert delivery.result == candidate.result and length(delivery.result) == 7
        assert delivery.pin == candidate.pin
        {:ok, history} = Library.new(delivery)
        access = %{right: right.id, purpose: true, access: true}

        for {locale, unit} <- [en: :kj, af: :kcal] do
          assert {:ok, %{delivery: ^delivery}} =
                   Library.read(history, subject, access, [input.snapshot], locale, unit)
        end

        assert {:error, :ineligible} =
                 Library.read(history, subject, access, [revoked.current], :en, :kj)

        {:ok, initial} = Continuity.new(delivery)
        {:ok, active} = Continuity.activate(initial, delivery.plan, true)
        assert_progress_replay(history, subject, access, health)

        assert {:error, :denied} = Journey.finish(request, context, input, available, consequence)
        assert {:ok, %{status: :paused}} = Continuity.pause(active, delivery.plan)
        assert {:ok, :held} = HeldRight.observe(payer.credentials, grant)
        assert {:ok, [original]} = Entitlements.plan_rights(payer.credentials)
        assert original.id == right.id
      end)
    end

    defp assert_progress_replay(history, subject, access, health) do
      entry = %{id: "day-1", period: :daily, value: "logged", health_fact: "synthetic-b"}
      operation = {:progress, subject, access.right, history.delivery.plan, entry.id}
      referral = {operation, entry.period, entry.value, entry.health_fact}

      # The standalone journey has no ProgressIntent migration. Reuse one Health
      # operation for both calls and verify the persisted observation on retry.
      observation = observation_input(entry.health_fact)

      refer = fn ^referral ->
        {:ok, %{id: receipt}} = FP004Lab.write(subject, health, observation)
        send(self(), {:checked, receipt})
        {:ok, receipt}
      end

      assert {:ok, logged} = Library.record(history, subject, access, entry, refer)

      assert {:ok, [%{value: "synthetic-a"}, %{id: receipt, value: "synthetic-b"}] = events} =
               FP004Lab.history(subject, health)

      assert_received {:checked, ^receipt}
      refute_received {:checked, _}
      assert {:ok, ^receipt} = Ecto.UUID.cast(receipt)

      saved = %{id: entry.id, period: entry.period, value: entry.value, health_receipt: receipt}
      assert logged.entries == %{entry.id => saved}

      assert logged.evidence == [
               {:progress_recorded, entry.id},
               {:health_observation_accepted, entry.id}
             ]

      assert {:ok, ^logged} = Library.record(logged, subject, access, entry, refer)
      assert_received {:checked, ^receipt}
      refute_received {:checked, _}
      assert {:ok, ^events} = FP004Lab.history(subject, health)
    end

    defp register_health(subject, right) do
      proof = %{session: Ecto.UUID.generate(), right: right, purpose: Ecto.UUID.generate()}
      owner = Ecto.UUID.generate()
      :ok = FP004Lab.register(subject, proof.session, right, proof.purpose, owner)
      :ok = FP004Lab.review(subject, owner)
      {:ok, _} = FP004Lab.write(subject, proof, observation_input("synthetic-a"))
      proof
    end

    defp observation_input(value) do
      %{
        operation_id: Ecto.UUID.generate(),
        kind: :observation,
        effective_at: ~U[2026-01-01 00:00:00Z],
        value: value
      }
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
