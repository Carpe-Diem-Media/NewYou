defmodule NewYou.Commerce.PricingLockWaitTest do
  use ExUnit.Case, async: false
  require Ash.Query

  alias Ecto.Adapters.SQL.Sandbox
  alias NewYou.Audit.{PricingAttempt, PricingOutcome}
  alias NewYou.Commerce.{OfferCatalogue, OfferVersion}
  alias NewYou.Identity.{IdentityGrant, Pricing, PricingGrants, Session}
  alias NewYou.Proof.{P805, P813HoldFixture}
  alias NewYou.Repo

  @plan %{
    "product" => "plan",
    "currency" => "ZAR",
    "plan_list_minor" => "20000",
    "amount_minor" => "20000",
    "assessment_list_minor" => "0",
    "assessment_discount_minor" => "0",
    "plan_discount_minor" => "0"
  }

  test "publication cannot outlive step-up while waiting on the active predecessor" do
    P805.with_credential_fixture(fn ->
      operator = NewYou.PricingFixtures.operator()
      {:ok, first} = OfferCatalogue.draft(operator, @plan, uuid())

      {:ok, active} =
        after_wait(OfferVersion, first.id, nil, fn ->
          OfferCatalogue.publish(operator, first.id, nil, uuid())
        end)

      {:ok, draft} = OfferCatalogue.draft(operator, @plan, uuid())
      request = uuid()
      deadline = shorten_step_up(operator)

      result =
        after_wait(OfferVersion, active.id, deadline, fn ->
          OfferCatalogue.publish(operator, draft.id, active.id, request)
        end)

      assert {:error, :forbidden} = result
      assert {:ok, %{offer_id: id}} = OfferCatalogue.effective(:plan)
      assert id == active.id
      assert Ash.get!(OfferVersion, draft.id, authorize?: false).state == :draft

      attempt =
        PricingAttempt
        |> Ash.Query.filter(request_id == ^request)
        |> Ash.read_one!(authorize?: false)

      refute attempt.completed
      assert is_nil(attempt.result_id)

      outcome =
        PricingOutcome
        |> Ash.Query.filter(attempt_id == ^attempt.id)
        |> Ash.read_one!(authorize?: false)

      assert outcome.outcome == :failed
    end)
  end

  test "waiting on the independent approval cannot extend the operator's step-up" do
    P805.with_credential_fixture(fn ->
      operator = NewYou.PricingFixtures.operator()
      {:ok, %{grant_id: id}} = Pricing.authorize(operator, :read)
      grant = Ash.get!(IdentityGrant, id, authorize?: false)
      deadline = shorten_step_up(operator)

      assert {:error, :forbidden} =
               after_wait(IdentityGrant, grant.approval_grant_id, deadline, fn ->
                 Pricing.authorize(operator, :read)
               end)
    end)
  end

  test "issuance rejects a requested expiry crossed while waiting on the approval grant" do
    P805.with_credential_fixture(fn ->
      approver = P813HoldFixture.factor_member()
      subject = P813HoldFixture.member()
      provisioner = P813HoldFixture.member()
      {:ok, :ok} = P813HoldFixture.step_up(approver, :pricing)
      now = DateTime.utc_now()

      approval =
        Ash.create!(
          IdentityGrant,
          %{
            role: :pricing_grant_approver,
            scope: :approve_pricing_read,
            subject_account_id: approver.id,
            target_account_id: subject.id,
            approver_account_id: provisioner.id,
            reason_code: :security_review,
            starts_at: DateTime.add(now, -60),
            expires_at: DateTime.add(now, 600)
          },
          action: :provision_fixture_pricing_grant,
          authorize?: false
        )

      issue = fn expiry ->
        PricingGrants.issue(approver.credentials, approval.id, subject.id, :pricing_read, expiry)
      end

      deadline = DateTime.add(DateTime.utc_now(), 2)

      assert {:error, :forbidden} =
               after_wait(IdentityGrant, approval.id, deadline, fn -> issue.(deadline) end)

      assert [] ==
               IdentityGrant
               |> Ash.Query.filter(approval_grant_id == ^approval.id)
               |> Ash.read!(authorize?: false)

      assert {:ok, %{scope: :pricing_read}} = issue.(DateTime.add(now, 300))
    end)
  end

  defp shorten_step_up(operator) do
    session = Ash.get!(Session, operator.session_id, authorize?: false)
    deadline = DateTime.add(DateTime.utc_now(), 2)
    Ash.update!(session, %{step_up_expires_at: deadline}, action: :set_step_up, authorize?: false)
    deadline
  end

  defp after_wait(resource, id, deadline, action) do
    parent = self()

    task =
      Task.async(fn ->
        receive do: (:start -> :ok)
        :ok = Sandbox.checkout(Repo, sandbox: false)

        try do
          send(parent, {:waiter, backend()})
          action.()
        after
          Sandbox.checkin(Repo)
        end
      end)

    :ok = P805.register_cleanup_worker(task.pid)

    assert {:ok, :ok} =
             Ash.transact(resource, fn ->
               holder = backend()

               resource
               |> Ash.Query.filter(id == ^id)
               |> Ash.Query.lock(:for_update)
               |> Ash.read_one!(authorize?: false)

               send(task.pid, :start)
               assert_receive {:waiter, waiter}, 5_000
               refute holder == waiter
               observe_wait(waiter, holder, deadline || DateTime.add(DateTime.utc_now(), 2))

               if deadline do
                 Process.sleep(DateTime.diff(deadline, DateTime.utc_now(), :millisecond) + 10)
                 assert DateTime.compare(DateTime.utc_now(), deadline) == :gt
                 assert blocked?(waiter, holder)
               end

               :ok
             end)

    Task.await(task, 10_000)
  end

  defp backend do
    [[pid]] = Repo.query!("SELECT pg_backend_pid()").rows
    pid
  end

  defp observe_wait(waiter, holder, deadline) do
    waiting = blocked?(waiter, holder)
    assert DateTime.compare(DateTime.utc_now(), deadline) == :lt

    unless waiting do
      Process.sleep(10)
      observe_wait(waiter, holder, deadline)
    end
  end

  defp blocked?(waiter, holder) do
    Repo.query!("SELECT $1::integer = ANY(pg_blocking_pids($2::integer))", [holder, waiter]).rows ==
      [[true]]
  end

  defp uuid, do: Ecto.UUID.generate()
end
