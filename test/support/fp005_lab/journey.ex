defmodule FP005Lab.Journey do
  @moduledoc """
  Disposable TEST bridge. A live FP-004 probe and a held synthetic payment
  source fence an in-memory request. The two completion observations are
  fictional values, never a write to Entitlements or a durable transaction.
  """
  alias FP005Lab.Catalogue
  alias NewYou.Commerce.PaymentConsequence
  alias NewYou.Entitlements
  alias NewYou.FP004Lab.{ContinuingHandoffProof, HeldRight, PlanRequestWitness, Protocol}
  alias NewYou.FP005Lab.RequestWitness

  @scope :scope_impact
  @owner :owner_impact
  def admit(%{subject: subject, health: health, grant: grant} = context, decision, input) do
    ref = {:fixture_plans_reference, subject, :fixture_original_request}

    with {:ok, right} <- held_source(context),
         {:ok, decisions} <- Protocol.history(@scope, @owner),
         true <- Enum.any?(decisions, &(&1.id == decision and &1.outcome == :eligible_automated)),
         {:ok, probe} <-
           ContinuingHandoffProof.prepare(subject, health, @scope, @owner, 1, decision),
         {:ok, pending} <- PlanRequestWitness.admit(PlanRequestWitness.new(subject), ref),
         {:ok, observed} <- PlanRequestWitness.observe(pending, ref, :handoff, probe, health),
         {:ok, candidate} <- Catalogue.compose(input),
         binding = {subject, right, grant, decision, candidate.digest},
         {:ok, request} <- RequestWitness.start(RequestWitness.new(binding), :first) do
      {:ok,
       %{
         request: request,
         probe: fn
           ^binding, credentials -> probe.(subject, credentials)
           _, _ -> {:error, :denied}
         end,
         binding: binding,
         handoff: {binding, observed},
         delivery: nil
       }}
    else
      _ -> {:error, :denied}
    end
  end

  def finish(
        %{binding: binding} = state,
        context,
        input,
        {:available, binding},
        {:owner_consequence, binding}
      ) do
    {subject, right, grant, _, digest} = binding

    with {^binding,
          %PlanRequestWitness{
            subject: ^subject,
            refs: %{fixture_original_request: :handoff_observed}
          }} <- state.handoff,
         %{subject: ^subject, grant: ^grant} <- context,
         {:ok, ^right} <- held_source(context),
         {:ok, :fixture_match} <- state.probe.(binding, context.health),
         {:ok, %{digest: ^digest} = candidate} <- Catalogue.compose(input),
         {:ok, request} <-
           RequestWitness.complete(
             state.request,
             :first,
             {:success, binding, :current_authority, :plan, :available, :owner_consequence}
           ),
         {:ok, receipt_id} <- FP005Lab.Receipt.record(binding) do
      delivery = %{
        receipt_id: receipt_id,
        subject: subject,
        right: right,
        plan: digest,
        pin: candidate.pin,
        result: candidate.result
      }

      {:ok, %{state | request: request, delivery: delivery}}
    else
      _ -> {:error, :denied}
    end
  end

  def finish(_, _, _, _, _), do: {:error, :denied}

  # A held status alone does not identify which of a recipient's rights was observed.
  defp held_source(%{subject: subject, session: session, grant: grant, health: %{right: right}}) do
    with {:ok, :held} <- HeldRight.observe(session, grant),
         {:ok, source} <- Ash.get(PaymentConsequence, grant, authorize?: false),
         {:ok, rights} <- Entitlements.plan_rights(session),
         true <-
           Enum.any?(rights, fn r ->
             r.id == right and r.recipient_id == subject and r.purchase_id == source.purchase_id and
               r.payment_id == source.payment_id
           end) do
      {:ok, right}
    else
      _ -> {:error, :denied}
    end
  end
end
