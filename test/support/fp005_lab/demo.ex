defmodule FP005Lab.Demo do
  @moduledoc "Synthetic paid fixture for one disposable TEST workspace."
  alias NewYou.{Commerce, FP004Lab, Identity}
  alias NewYou.FP004Lab.{Fixture, Protocol}
  alias NewYou.Privacy.SyntheticSuppression
  alias NewYou.Proof.{P805, PlanPaymentObservation}

  def migrate do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
    :ok = Fixture.migrate()
    :ok = Protocol.Fixture.migrate()
    :ok = FP005Lab.ReceiptMigration.migrate()
    :ok = FP005Lab.WorkspaceMigration.migrate()
    :ok = FP005Lab.FoodMigration.migrate()
  end

  def start, do: start(:scope_impact, :owner_impact)
  def second_purchase, do: start(:scope_b, :owner_b)
  def third_purchase, do: start(:scope_a, :owner_a)

  defp start(scope, owner) do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
    payer = session()
    purchase = accept(payer)
    original = observation(purchase)
    {:ok, _} = Commerce.apply_payment_observation(original)
    {:ok, [grant]} = Commerce.open_plan_payment_consequences(purchase.id)
    {:ok, right} = Commerce.deliver_plan_payment_consequence(grant)
    {health, health_owner} = register_health(payer.account_id, right.id)
    :ok = Protocol.setup(scope, owner, {payer.account_id, right.id})

    :ok =
      Protocol.approve(scope, owner, 1, DateTime.add(DateTime.utc_now(), 7200))

    :ok = Protocol.activate(scope, owner, 1)

    correction =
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

    ctx = %{
      purchase_id: purchase.id,
      health_owner: health_owner,
      staff: Map.new([:editor, :reviewer, :publisher, :safety], &{&1, Ecto.UUID.generate()}),
      scope: scope,
      owner: owner,
      correction: correction,
      subject: payer.account_id,
      grant: grant,
      session: payer.credentials,
      health: health
    }

    :ok = FP005Lab.Workspace.open(ctx)
    ctx
  end

  defp register_health(subject, right) do
    proof = %{session: Ecto.UUID.generate(), right: right, purpose: Ecto.UUID.generate()}
    owner = Ecto.UUID.generate()
    :ok = FP004Lab.register(subject, proof.session, right, proof.purpose, owner)
    :ok = FP004Lab.review(subject, owner)

    {proof, owner}
  end

  def observation_input(value) do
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
