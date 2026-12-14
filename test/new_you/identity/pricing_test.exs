defmodule NewYou.Identity.PricingTest do
  use ExUnit.Case, async: false

  alias NewYou.Identity.{IdentityGrant, Pricing}

  test "requires a current scoped grant, stepped-up session and rechecks revocation" do
    NewYou.Proof.P805.with_credential_fixture(fn ->
      session = NewYou.PricingFixtures.operator()

      assert {:ok, %{actor_id: actor, grant_id: grant_id, version: 1}} =
               Pricing.authorize(session, :read)

      assert {:ok, %{}} = Pricing.authorize(session, :draft)
      assert {:error, :forbidden} = Pricing.authorize(%{}, :read)
      assert {:error, :forbidden} = Pricing.authorize(session, :unknown)
      assert {:error, :forbidden} = Pricing.authorize(session, :read, true)

      assert {:ok, {:ok, %{grant_id: ^grant_id}}} =
               Ash.transact([IdentityGrant], fn ->
                 Pricing.authorize(session, :read, true)
               end)

      grant = Ash.get!(IdentityGrant, grant_id, authorize?: false)

      assert {:ok, %{state: :revoked}} =
               Ash.update(grant, %{actor_id: actor, reason_code: :security_review},
                 action: :revoke,
                 authorize?: false
               )

      assert {:error, :forbidden} = Pricing.authorize(session, :read)
      assert {:error, :forbidden} = Pricing.authorize(session, :draft)
    end)
  end

  test "issuance requires an independently scoped approver" do
    NewYou.Proof.P805.with_credential_fixture(fn ->
      alias NewYou.Proof.P813HoldFixture, as: Fixture
      approver = Fixture.factor_member()
      provisioner = Fixture.member()
      subject = Fixture.member()
      now = DateTime.utc_now()
      expires = DateTime.add(now, 600)
      {:ok, :ok} = Fixture.step_up(approver, :pricing)

      make_approval = fn target ->
        Ash.create!(
          IdentityGrant,
          %{
            role: :pricing_grant_approver,
            scope: :approve_pricing_read,
            subject_account_id: approver.id,
            target_account_id: target,
            approver_account_id: provisioner.id,
            reason_code: :security_review,
            starts_at: DateTime.add(now, -60),
            expires_at: DateTime.add(now, 1200)
          },
          action: :provision_fixture_pricing_grant,
          authorize?: false
        )
      end

      approval = make_approval.(subject.id)

      assert {:error, :forbidden} =
               NewYou.Identity.PricingGrants.issue(
                 approver.credentials,
                 approval.id,
                 subject.id,
                 :pricing_draft,
                 expires
               )

      assert {:ok, %{scope: :pricing_read}} =
               NewYou.Identity.PricingGrants.issue(
                 approver.credentials,
                 approval.id,
                 subject.id,
                 :pricing_read,
                 expires
               )

      self_approval = make_approval.(approver.id)

      assert {:error, :forbidden} =
               NewYou.Identity.PricingGrants.issue(
                 approver.credentials,
                 self_approval.id,
                 approver.id,
                 :pricing_read,
                 expires
               )
    end)
  end

  test "locked authorization orders revocation after the protected transaction" do
    NewYou.Proof.P805.with_credential_fixture(fn ->
      session = NewYou.PricingFixtures.operator()
      {:ok, %{actor_id: actor, grant_id: grant_id}} = Pricing.authorize(session, :read)
      grant = Ash.get!(IdentityGrant, grant_id, authorize?: false)
      parent = self()

      task =
        Task.async(fn ->
          scenario = NewYou.Proof.Scenario.start()

          try do
            NewYou.Proof.Concurrent.run(
              scenario,
              %{
                authorization: fn ->
                  Ash.transact([IdentityGrant], fn ->
                    {:ok, _} = Pricing.authorize(session, :read, true)
                    send(parent, {:authorization_locked, self()})

                    receive do
                      :finish -> :committed
                    end
                  end)
                end,
                revocation: fn ->
                  send(parent, {:revoker_ready, self()})

                  receive do
                    :start -> :ok
                  end

                  result =
                    Ash.update(grant, %{actor_id: actor, reason_code: :security_review},
                      action: :revoke,
                      authorize?: false
                    )

                  send(parent, {:revoked, result})
                  :revoked
                end
              },
              timeout: 15_000
            )
          after
            NewYou.Proof.Scenario.stop(scenario)
          end
        end)

      assert_receive {:authorization_locked, authorizer}, 5_000
      assert_receive {:revoker_ready, revoker}, 5_000
      send(revoker, :start)
      refute_receive {:revoked, _}, 200
      send(authorizer, :finish)
      assert_receive {:revoked, {:ok, %{state: :revoked}}}, 5_000
      assert {:ok, %{outcomes: outcomes}} = Task.await(task, 15_000)
      assert outcomes.authorization.backend_pid != outcomes.revocation.backend_pid
      assert {:error, :forbidden} = Pricing.authorize(session, :read)
    end)
  end

  test "denies a missing or expired grant with an otherwise valid session" do
    NewYou.Proof.P805.with_credential_fixture(fn ->
      alias NewYou.Proof.P813HoldFixture, as: Fixture
      subject = Fixture.factor_member()
      approver = Fixture.member()
      provisioner = Fixture.member()
      {:ok, :ok} = Fixture.step_up(subject, :pricing)
      assert {:error, :forbidden} = Pricing.authorize(subject.credentials, :read)
      assert Pricing.authenticated_actor_id(subject.credentials) == subject.id
      assert Pricing.authenticated_actor_id(%{}) == nil
      now = DateTime.utc_now()

      attrs = %{
        target_account_id: subject.id,
        reason_code: :security_review,
        starts_at: DateTime.add(now, -120),
        expires_at: DateTime.add(now, 600)
      }

      approval =
        Ash.create!(
          IdentityGrant,
          Map.merge(attrs, %{
            role: :pricing_grant_approver,
            scope: :approve_pricing_read,
            subject_account_id: approver.id,
            approver_account_id: provisioner.id
          }),
          action: :provision_fixture_pricing_grant,
          authorize?: false
        )

      Ash.create!(
        IdentityGrant,
        Map.merge(attrs, %{
          role: :pricing,
          scope: :pricing_read,
          subject_account_id: subject.id,
          approver_account_id: approver.id,
          approval_grant_id: approval.id,
          expires_at: DateTime.add(now, -60)
        }),
        action: :provision_fixture_pricing_grant,
        authorize?: false
      )

      assert {:error, :forbidden} = Pricing.authorize(subject.credentials, :read)
    end)
  end

  test "revocation committed on another connection prevents a later locked decision" do
    NewYou.Proof.P805.with_credential_fixture(fn ->
      session = NewYou.PricingFixtures.operator()
      {:ok, %{actor_id: actor, grant_id: grant_id}} = Pricing.authorize(session, :read)
      grant = Ash.get!(IdentityGrant, grant_id, authorize?: false)
      parent = self()

      task =
        Task.async(fn ->
          scenario = NewYou.Proof.Scenario.start()

          try do
            NewYou.Proof.Concurrent.run(
              scenario,
              %{
                revocation: fn ->
                  {:ok, _} =
                    Ash.update(grant, %{actor_id: actor, reason_code: :security_review},
                      action: :revoke,
                      authorize?: false
                    )

                  send(parent, :revocation_committed)
                  :revoked
                end,
                authorization: fn ->
                  send(parent, {:authorizer_ready, self()})

                  receive do
                    :start -> :ok
                  end

                  Ash.transact([IdentityGrant], fn ->
                    case Pricing.authorize(session, :read, true) do
                      {:error, :forbidden} -> :denied
                      _ -> :allowed
                    end
                  end)
                end
              },
              timeout: 15_000
            )
          after
            NewYou.Proof.Scenario.stop(scenario)
          end
        end)

      assert_receive {:authorizer_ready, authorizer}, 5_000
      assert_receive :revocation_committed, 5_000
      send(authorizer, :start)
      assert {:ok, %{outcomes: outcomes}} = Task.await(task, 15_000)
      assert outcomes.authorization.backend_pid != outcomes.revocation.backend_pid
      assert outcomes.authorization.outcome == [:ok, :denied]
    end)
  end
end
