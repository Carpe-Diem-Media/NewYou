defmodule NewYou.Proof.DeclarationFixtures do
  @moduledoc false
  import ExUnit.Assertions
  import NewYou.Commerce.OfferFixtures
  alias NewYou.Commerce.PaidFixtureBundle
  alias NewYou.Entitlements.{AssessmentCreditEvidence, PlanRight}
  alias NewYou.Privacy.SyntheticSuppression
  alias NewYou.Proof.{P805, RecoveryScenarios}
  alias NewYou.Identity
  alias NewYou.Temperament.Declaration
  require Ash.Query

  # Hold the first actual effect uncommitted until PostgreSQL identifies it as
  # the second connection's blocker. The fixture owner observes committed state.
  def contend(first, second, while_blocked \\ fn -> :ok end) do
    holder = fn barrier ->
      {:ok, result} =
        Ash.transact(Declaration, fn ->
          result = first.()
          barrier.()
          result
        end)

      result
    end

    contend_at_commit(holder, second, while_blocked)
  end

  # Some owners require a top-level transaction. Their own pre-commit
  # checkpoint can hold the first connection at the same PostgreSQL barrier.
  def contend_at_commit(first, second, while_blocked \\ fn -> :ok end) do
    parent = self()

    barrier = fn ->
      send(parent, {:held, P805.scalar("SELECT pg_backend_pid()")})

      receive do
        :commit -> :ok
      after
        10_000 -> raise "selection barrier timed out"
      end
    end

    holder = P805.independent_fixture_task(fn -> first.(barrier) end)

    assert_receive {:held, blocker}, 5_000

    contender =
      P805.independent_fixture_task(fn ->
        send(parent, {:waiting, P805.scalar("SELECT pg_backend_pid()")})
        second.()
      end)

    try do
      assert_receive {:waiting, waiter}, 5_000
      assert length(Enum.uniq([blocker, waiter, P805.scalar("SELECT pg_backend_pid()")])) == 3
      await_block(waiter, blocker, 150)
      while_blocked.()
    after
      send(holder.pid, :commit)
    end

    {Task.await(holder, 10_000), Task.await(contender, 10_000)}
  end

  defp await_block(_, _, 0), do: flunk("expected PostgreSQL contention")

  defp await_block(waiter, blocker, remaining) do
    unless P805.scalar("SELECT $2::integer = ANY(pg_blocking_pids($1))", [waiter, blocker]) do
      Process.sleep(10)
      await_block(waiter, blocker, remaining - 1)
    end
  end

  def contest(right) do
    payment = Ash.get!(NewYou.Commerce.VerifiedPayment, right.payment_id, authorize?: false)

    receipt =
      Ash.get!(NewYou.Commerce.HostedPaymentReceipt, payment.fixture_receipt_id,
        authorize?: false
      )

    data = %{
      "scope" => "newyou_dispute_fixture",
      "reference" => receipt.reference,
      "transaction" => payment.fixture_transaction_id,
      "id" => large_provider_id(),
      "amount" => 39_900,
      "currency" => "ZAR",
      "revision" => 1,
      "outcome" => "contested"
    }

    {:ok, observation} = NewYou.Commerce.FixtureDisputeEvidence.normalize_discovery(data)

    {:ok, event} =
      NewYou.Commerce.FixtureDisputeEvidence.record_discovery(
        :crypto.hash(:sha256, Jason.encode!(data)),
        observation
      )

    :ok = NewYou.Commerce.apply_fixture_dispute_receipt(event.id)
    assert {:ok, :suspend} = NewYou.Commerce.FixtureDisputes.right_effect(payment.id, :plan)
  end

  def restrict(party, :session), do: Identity.revoke_session(party.credentials)

  def restrict(party, :withdrawal),
    do:
      SyntheticSuppression.withdraw_declarations(
        proof(%{scope: :withdraw_declarations, subject_id: party.account_id})
      )

  def restrict(party, :deletion),
    do:
      SyntheticSuppression.suppress(
        proof(%{scope: :completed_deletion, subject_id: party.account_id})
      )

  def rows(resource, party) do
    resource
    |> Ash.Query.filter(recipient_id == ^party.account_id)
    |> Ash.Query.sort(:id)
    |> Ash.read!(authorize?: false)
  end

  def permit(party), do: proof(%{scope: :allow_declarations, subject_id: party.account_id})

  def expected_components(:plan), do: [:plan]
  def expected_components(:bundle), do: [:assessment, :plan]

  def with_source(product, callback) do
    P805.with_fixture(fn ->
      case product do
        :plan ->
          party = verified_party()
          assert {:ok, _} = set_credit(party, :available_unused, %{credit_id: uuid()})
          plan = PaidFixtureBundle.grant_unrelated_plan!(party)
          callback.(party, plan.purchase_id)

        :bundle ->
          PaidFixtureBundle.with_paid_bundle(fn paid ->
            callback.(paid.recipient, paid.accepted.purchase_id)
          end)
      end
    end)
  end

  def allow(party) do
    assert :ok = SyntheticSuppression.allow_declarations(permit(party))
  end

  def rights(%{account_id: id}) do
    rows =
      PlanRight
      |> Ash.Query.filter(recipient_id == ^id)
      |> Ash.Query.sort(:id)
      |> Ash.read!(authorize?: false)

    {rows, Ash.get!(AssessmentCreditEvidence, id, authorize?: false)}
  end

  def with_recovered_source(callback) do
    P805.with_credential_fixture(fn ->
      {request, registration} = RecoveryScenarios.account()
      {:ok, old} = Identity.authenticate_password(request.email, request.password)
      :ok = SyntheticSuppression.register(old)
      party = %{account_id: registration.account_id, credentials: old}
      {:ok, _} = set_credit(party, :none)
      plan = PaidFixtureBundle.grant_unrelated_plan!(party)
      before = rights(party)
      :ok = Identity.request_recovery(request.email, "af", operation())
      {:ok, [recovery]} = RecoveryScenarios.cases(party.account_id)
      {:ok, bearer} = RecoveryScenarios.delivery(recovery, request.email)
      assert {:ok, :accepted} = Identity.submit_recovery_proof(bearer, operation())
      password = "replacement synthetic fixture password"
      assert {:ok, :completed} = Identity.complete_recovery(bearer, password, operation())
      {:ok, fresh} = Identity.authenticate_password(request.email, password)
      callback.(party, plan.purchase_id, fresh)
      assert rights(party) == before
    end)
  end
end
