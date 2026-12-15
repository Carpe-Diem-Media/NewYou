defmodule NewYou.Audit.PricingTest do
  use NewYou.DataCase, async: false
  require Ash.Query

  test "admission failure closes the protected effect" do
    with_credentials(fn ->
      session = NewYou.PricingFixtures.operator()
      {:ok, authority} = NewYou.Identity.Pricing.authorize(session, :draft)

      Process.put({NewYou.Audit.Pricing, :admission_checkpoint}, :fail)

      assert {:error, :evidence_admission_unavailable} =
               NewYou.Audit.Pricing.run(
                 authority,
                 :draft,
                 nil,
                 nil,
                 Ecto.UUID.generate(),
                 %{},
                 fn ->
                   flunk("effect must not run")
                 end,
                 session
               )

      Process.delete({NewYou.Audit.Pricing, :admission_checkpoint})
    end)
  end

  test "failed attempts are terminal and bindings cannot change" do
    with_credentials(fn ->
      session = NewYou.PricingFixtures.operator()
      {:ok, authority} = NewYou.Identity.Pricing.authorize(session, :read)
      request = Ecto.UUID.generate()

      assert {:error, :rejected} =
               NewYou.Audit.Pricing.run(
                 authority,
                 :read,
                 nil,
                 nil,
                 request,
                 %{},
                 fn -> {:error, :rejected} end,
                 session
               )

      assert {:error, :attempt_failed} =
               NewYou.Audit.Pricing.run(
                 authority,
                 :read,
                 nil,
                 nil,
                 request,
                 %{},
                 fn -> flunk("failed attempt ran again") end,
                 session
               )

      assert {:error, :evidence_admission_unavailable} =
               NewYou.Audit.Pricing.run(
                 authority,
                 :withdraw,
                 nil,
                 nil,
                 request,
                 %{},
                 fn -> flunk("binding mismatch") end,
                 session
               )
    end)
  end

  test "recovery closes an abandoned admission without running its effect" do
    with_credentials(fn ->
      session = NewYou.PricingFixtures.operator()
      {:ok, authority} = NewYou.Identity.Pricing.authorize(session, :draft)
      request = Ecto.UUID.generate()
      Process.put({NewYou.Audit.Pricing, :outcome_checkpoint}, :fail)

      assert {:error, :evidence_outcome_unavailable} =
               NewYou.Audit.Pricing.run(
                 authority,
                 :draft,
                 nil,
                 nil,
                 request,
                 %{},
                 fn -> {:error, :rejected} end,
                 session
               )

      Process.delete({NewYou.Audit.Pricing, :outcome_checkpoint})

      assert {:ok, [attempt]} =
               NewYou.Audit.PricingAttempt
               |> Ash.Query.filter(request_id == ^request)
               |> Ash.read(authorize?: false)

      refute attempt.completed
      assert :ok = NewYou.Audit.Pricing.recover(attempt.id)

      assert {:ok, [outcome]} =
               NewYou.Audit.PricingOutcome
               |> Ash.Query.filter(attempt_id == ^attempt.id)
               |> Ash.read(authorize?: false)

      assert outcome.outcome == :failed

      assert {:error, :attempt_failed} =
               NewYou.Audit.Pricing.run(
                 authority,
                 :draft,
                 nil,
                 nil,
                 request,
                 %{},
                 fn -> flunk("closed attempt ran") end,
                 session
               )
    end)
  end

  test "recovery serializes with an in-flight committed effect" do
    with_credentials(fn ->
      session = NewYou.PricingFixtures.operator()
      {:ok, authority} = NewYou.Identity.Pricing.authorize(session, :draft)
      request = Ecto.UUID.generate()
      offer_id = Ecto.UUID.generate()
      parent = self()

      worker =
        Task.async(fn ->
          :ok = Ecto.Adapters.SQL.Sandbox.checkout(NewYou.Repo, sandbox: false)

          try do
            NewYou.Audit.Pricing.run(
              authority,
              :draft,
              nil,
              nil,
              request,
              %{},
              fn ->
                send(parent, :effect_locked)

                receive do
                  :continue -> :ok
                end

                Ash.create(
                  NewYou.Commerce.OfferVersion,
                  %{
                    id: offer_id,
                    product: :plan,
                    price_version: Ecto.UUID.generate(),
                    currency: "ZAR",
                    amount_minor: 100,
                    plan_list_minor: 100,
                    plan_discount_minor: 0,
                    assessment_list_minor: 0,
                    assessment_discount_minor: 0
                  },
                  action: :draft,
                  authorize?: false
                )
              end,
              session
            )
          after
            Ecto.Adapters.SQL.Sandbox.checkin(NewYou.Repo)
          end
        end)

      assert_receive :effect_locked, 5_000

      assert {:ok, [attempt]} =
               NewYou.Audit.PricingAttempt
               |> Ash.Query.filter(request_id == ^request)
               |> Ash.read(authorize?: false)

      recovery =
        Task.async(fn ->
          :ok = Ecto.Adapters.SQL.Sandbox.checkout(NewYou.Repo, sandbox: false)

          try do
            send(parent, :recovery_started)
            NewYou.Audit.Pricing.recover(attempt.id)
          after
            Ecto.Adapters.SQL.Sandbox.checkin(NewYou.Repo)
          end
        end)

      assert_receive :recovery_started, 5_000
      send(worker.pid, :continue)
      assert {:ok, %{id: ^offer_id}} = Task.await(worker, 10_000)
      assert :ok = Task.await(recovery, 10_000)

      assert {:ok, [outcome]} =
               NewYou.Audit.PricingOutcome
               |> Ash.Query.filter(attempt_id == ^attempt.id)
               |> Ash.read(authorize?: false)

      assert outcome.outcome == :succeeded
    end)
  end

  test "denials retain only the supplied attributable identifiers" do
    actor = Ecto.UUID.generate()
    assert :ok = NewYou.Audit.Pricing.denied(:approve, nil, actor)

    assert {:ok, [record]} =
             NewYou.Audit.PricingDenial
             |> Ash.Query.filter(actor_id == ^actor)
             |> Ash.read(authorize?: false)

    assert record.actor_id == actor
    assert record.operation == :approve
  end

  test "committed offer is replayed without another effect and rechecks authority" do
    with_credentials(fn ->
      session = NewYou.PricingFixtures.operator()
      {:ok, authority} = NewYou.Identity.Pricing.authorize(session, :draft)
      request = Ecto.UUID.generate()
      offer_id = Ecto.UUID.generate()

      effect = fn ->
        Ash.create(
          NewYou.Commerce.OfferVersion,
          %{
            id: offer_id,
            product: :plan,
            price_version: Ecto.UUID.generate(),
            currency: "ZAR",
            amount_minor: 100,
            plan_list_minor: 100,
            plan_discount_minor: 0,
            assessment_list_minor: 0,
            assessment_discount_minor: 0
          },
          action: :draft,
          authorize?: false
        )
      end

      args = [authority, :draft, nil, nil, request, %{terms_digest: String.duplicate("a", 64)}]
      Process.put({NewYou.Audit.Pricing, :outcome_checkpoint}, :fail)

      assert {:error, :evidence_outcome_unavailable} =
               apply(NewYou.Audit.Pricing, :run, args ++ [effect, session])

      Process.delete({NewYou.Audit.Pricing, :outcome_checkpoint})
      assert {:ok, offer} = Ash.get(NewYou.Commerce.OfferVersion, offer_id, authorize?: false)
      assert offer.id == offer_id

      assert {:ok, [attempt]} =
               NewYou.Audit.PricingAttempt
               |> Ash.Query.filter(request_id == ^request)
               |> Ash.read(authorize?: false)

      assert attempt.completed
      assert :ok = NewYou.Audit.Pricing.recover(attempt.id)

      assert {:ok, [_]} =
               NewYou.Audit.PricingOutcome
               |> Ash.Query.filter(attempt_id == ^attempt.id)
               |> Ash.read(authorize?: false)

      assert {:error, :evidence_admission_unavailable} =
               apply(
                 NewYou.Audit.Pricing,
                 :run,
                 args ++ [fn -> flunk("effect repeated") end, %{}]
               )

      assert {:ok, replay} =
               apply(
                 NewYou.Audit.Pricing,
                 :run,
                 args ++ [fn -> flunk("effect repeated") end, session]
               )

      assert replay.id == offer_id
    end)
  end

  test "effect rolls back when the outcome cannot be recorded" do
    with_credentials(fn ->
      session = NewYou.PricingFixtures.operator()
      {:ok, authority} = NewYou.Identity.Pricing.authorize(session, :draft)
      id = Ecto.UUID.generate()

      effect = fn ->
        {:ok, _} =
          Ash.create(
            NewYou.Commerce.OfferVersion,
            %{
              id: id,
              product: :plan,
              price_version: Ecto.UUID.generate(),
              currency: "ZAR",
              amount_minor: 100,
              plan_list_minor: 100,
              plan_discount_minor: 0,
              assessment_list_minor: 0,
              assessment_discount_minor: 0
            },
            action: :draft,
            authorize?: false
          )

        {:ok, %{}}
      end

      assert {:error, :evidence_outcome_unavailable} =
               NewYou.Audit.Pricing.run(
                 authority,
                 :draft,
                 nil,
                 nil,
                 Ecto.UUID.generate(),
                 %{},
                 effect,
                 session
               )

      assert {:error, _} = Ash.get(NewYou.Commerce.OfferVersion, id, authorize?: false)
    end)
  end

  defp with_credentials(fun) do
    original = Application.fetch_env(:new_you, :identity_mfa_keyring)

    try do
      NewYou.Proof.P805.with_credential_fixture(fn ->
        Application.put_env(:new_you, :identity_mfa_keyring, %{
          active_version: "p813",
          keys: %{"p813" => :crypto.strong_rand_bytes(32)}
        })

        fun.()
      end)
    after
      case original do
        {:ok, value} -> Application.put_env(:new_you, :identity_mfa_keyring, value)
        :error -> Application.delete_env(:new_you, :identity_mfa_keyring)
      end
    end
  end
end
