defmodule NewYou.Commerce.FixtureCommercialDecisions do
  @moduledoc false

  alias NewYou.{Audit, Entitlements}
  alias NewYou.Commerce.{FixtureCommercialDecision, FixtureCorrectionSource, FixtureRefunds}
  alias NewYou.Commerce.{FixtureDisputes, FixtureRefund, OfferAdmission, Purchase}
  alias NewYou.Identity.{FixtureCommercialGrants, PrivilegedAccess}
  alias NewYou.Privacy.FixtureCommercialPurposes

  @unavailable {:error, :commercial_correction_unavailable}
  @approval_max_seconds 24 * 60 * 60

  require Ash.Query

  def propose(credentials, grant_id, request), do: propose(credentials, grant_id, request, :owner)

  defp propose(credentials, grant_id, %{purchase_id: id} = request, operator_case_id) do
    run(credentials, id, grant_id, :propose, fn ->
      with {:ok, id} <- Ecto.UUID.cast(id),
           {:ok, %Purchase{} = purchase} <- FixtureCorrectionSource.lock_purchase(id),
           :ok <- require_operator_source(operator_case_id, purchase, request[:payment_id]),
           {:ok, authority} <-
             authorize(credentials, grant_id, purchase, :finance_correct_propose),
           :ok <- require_purpose(purchase),
           {:ok, operation} <- operation(request),
           {:ok, prior} <- prior_proposal(id, operation) do
        propose_once(prior, purchase, authority, operation, request)
      else
        _ -> @unavailable
      end
    end)
  end

  defp propose(credentials, grant_id, _, _), do: deny(credentials, nil, grant_id, :propose)

  @proposal_fields [:payment_id, :allocation, :amount_minor, :reason]

  defp propose_once(nil, purchase, authority, operation, request) do
    attrs = Map.take(request, @proposal_fields)

    with {:ok, binding} <- binding(purchase, request),
         {:ok, decision} <-
           Ash.create(
             FixtureCommercialDecision,
             Map.merge(attrs, %{
               purchase_id: purchase.id,
               maker_id: authority.actor.id,
               binding: binding,
               operation_id: operation
             }),
             action: :propose,
             authorize?: false
           ),
         {:ok, _} <- evidence(decision, authority, :fixture_commercial_correction_proposed) do
      {:ok, decision}
    else
      _ -> @unavailable
    end
  end

  # A replay returns the original decision only for the same maker and exact
  # request. Its later lifecycle stays as committed; no second proposal or
  # evidence is created.
  defp propose_once(prior, _purchase, authority, _operation, request) do
    if prior.maker_id == authority.actor.id and
         Map.take(prior, @proposal_fields) == Map.take(request, @proposal_fields),
       do: {:ok, prior},
       else: @unavailable
  end

  defp operation(%{operation_id: id}) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> {:ok, id}
      :error -> @unavailable
    end
  end

  defp operation(_), do: {:ok, nil}

  defp prior_proposal(_case_id, nil), do: {:ok, nil}

  defp prior_proposal(case_id, operation) do
    FixtureCommercialDecision
    |> Ash.Query.filter(purchase_id == ^case_id and operation_id == ^operation)
    |> Ash.read_one(authorize?: false)
  end

  @operator_intents [:propose, :approve, :reject, :withdraw, :apply, :reconcile, :close]

  # A browser mutation outside the Finance view or without its exact decision
  # binding never reaches an owner operation. It still leaves the same bounded
  # denial evidence as an owner refusal, keyed only by references the actor held.
  def refuse_operator(credentials, reference, grant_id, intent, view)
      when intent in @operator_intents and view in ["finance", "support"] do
    Audit.FixtureCommercialDenials.record(credentials, reference, grant_id, intent, view)
    @unavailable
  end

  def refuse_operator(_, _, _, _, _), do: @unavailable

  def review(credentials, grant_id, id, action),
    do: review(credentials, grant_id, id, action, :owner)

  defp review(credentials, grant_id, id, action, operator_case_id)
       when action in [:approve, :reject] do
    run(credentials, id, grant_id, action, fn ->
      with {:ok, decision, purchase} <- lock_decision(id),
           :ok <- require_operator_source(operator_case_id, purchase, decision.payment_id),
           %FixtureCommercialDecision{state: :proposed} <- decision,
           {:ok, authority} <-
             authorize(credentials, grant_id, purchase, :finance_correct_approve),
           true <- decision.maker_id != authority.actor.id,
           :ok <- require_purpose(purchase),
           {:ok, reviewed} <- record_review(action, decision, purchase, authority),
           {:ok, _} <-
             evidence(reviewed, authority, evidence_type(action)) do
        {:ok, reviewed}
      else
        _ -> @unavailable
      end
    end)
  end

  defp review(credentials, grant_id, id, :withdraw, operator_case_id) do
    run(credentials, id, grant_id, :withdraw, fn ->
      with {:ok, decision, purchase} <- lock_decision(id),
           :ok <- require_operator_source(operator_case_id, purchase, decision.payment_id),
           %{state: state} = decision when state in [:proposed, :approved] <- decision,
           {:ok, authority} <-
             authorize(credentials, grant_id, purchase, :finance_correct_propose),
           true <- decision.maker_id == authority.actor.id,
           :ok <- require_purpose(purchase),
           {:ok, withdrawn} <- Ash.update(decision, %{}, action: :withdraw, authorize?: false),
           :ok <- checkpoint(:withdrawn),
           {:ok, _} <- evidence(withdrawn, authority, :fixture_commercial_correction_withdrawn) do
        {:ok, withdrawn}
      else
        _ -> @unavailable
      end
    end)
  end

  defp review(_, _, _, _, _), do: @unavailable

  def apply_approval(credentials, grant_id, id),
    do: apply_approval(credentials, grant_id, id, :owner)

  defp apply_approval(credentials, grant_id, id, operator_case_id) do
    run(credentials, id, grant_id, :apply, fn ->
      with {:ok, decision, purchase} <- lock_decision(id),
           :ok <- require_operator_source(operator_case_id, purchase, decision.payment_id),
           %FixtureCommercialDecision{state: :approved} <- decision,
           checker_id = decision.review["reviewer_id"],
           {:ok, authority} <-
             authorize(credentials, grant_id, purchase, :finance_correct_apply, [checker_id]),
           true <- authority.actor.id != checker_id do
        consume_current(decision, purchase, authority, checker_id)
      else
        _ -> @unavailable
      end
    end)
  end

  def finish(credentials, grant_id, id, action),
    do: finish(credentials, grant_id, id, action, :owner)

  defp finish(credentials, grant_id, id, action, operator_case_id)
       when action in [:reconcile, :close] do
    scope = if action == :reconcile, do: :finance_reconcile, else: :finance_close

    with false <- Ash.DataLayer.in_transaction?(Purchase),
         {:ok, {:ok, state}} <-
           FixtureCorrectionSource.transact(fn ->
             finish_locked(credentials, grant_id, id, scope, action, operator_case_id)
           end) do
      {:ok, state}
    else
      _ -> deny(credentials, id, grant_id, action)
    end
  end

  defp finish(_, _, _, _, _), do: @unavailable

  defp finish_locked(credentials, grant_id, id, scope, action, operator_case_id) do
    with {:ok, decision, purchase} <- lock_decision(id),
         :ok <- require_operator_source(operator_case_id, purchase, decision.payment_id),
         %FixtureCommercialDecision{state: :applied} <- decision,
         {:ok, authority} <- authorize(credentials, grant_id, purchase, scope),
         :ok <- require_purpose(purchase),
         {:ok, %FixtureRefund{} = refund} <-
           Ash.get(FixtureRefund, decision.refund_id, authorize?: false),
         true <- refund.purchase_id == purchase.id and refund.payment_id == decision.payment_id,
         {:ok, current} <- finish_action(action, decision, refund, authority) do
      {:ok, %{id: current.id, closed_at: current.closed_at, refund_state: refund.state}}
    else
      _ -> @unavailable
    end
  end

  @doc "Run one browser correction only after checking its current case source under the Purchase lock."
  @spec operator_action(map(), Ecto.UUID.t(), Ecto.UUID.t(), atom(), map()) ::
          {:ok, map()} | {:error, :commercial_correction_unavailable}
  def operator_action(credentials, grant_id, case_id, action, request) do
    with {:ok, case_id} <- Ecto.UUID.cast(case_id) do
      operator_action_for(credentials, grant_id, case_id, action, request)
    else
      _ -> @unavailable
    end
  end

  defp operator_action_for(credentials, grant_id, case_id, :propose, request)
       when is_map(request),
       do:
         propose(
           credentials,
           grant_id,
           Map.put(request, :purchase_id, case_id),
           {:operator, case_id}
         )

  defp operator_action_for(credentials, grant_id, case_id, action, %{decision_id: id})
       when action in [:approve, :reject, :withdraw],
       do: review(credentials, grant_id, id, action, {:operator, case_id})

  defp operator_action_for(credentials, grant_id, case_id, :apply, %{decision_id: id}),
    do: apply_approval(credentials, grant_id, id, {:operator, case_id})

  defp operator_action_for(credentials, grant_id, case_id, action, %{decision_id: id})
       when action in [:reconcile, :close],
       do: finish(credentials, grant_id, id, action, {:operator, case_id})

  defp operator_action_for(_, _, _, _, _), do: @unavailable

  defp require_operator_source(:owner, _purchase, _payment_id), do: :ok

  defp require_operator_source(
         {:operator, case_id},
         %Purchase{id: case_id} = purchase,
         payment_id
       ),
       do:
         NewYou.Commerce.FixtureCommercialCases.operator_mutation_allowed_locked(
           purchase,
           payment_id
         )

  defp require_operator_source(_, _, _), do: @unavailable

  defp finish_action(:reconcile, decision, refund, authority) do
    with :ok <- FixtureRefunds.schedule_known_evidence_locked(refund),
         {:ok, _} <-
           evidence(
             decision,
             authority,
             :fixture_commercial_correction_reconciled,
             Ash.UUID.generate()
           ) do
      {:ok, decision}
    end
  end

  defp finish_action(:close, decision, %{state: :processed} = refund, authority)
       when refund.allocation == :excess or not is_nil(refund.acknowledged_at) do
    if decision.closed_at do
      {:ok, decision}
    else
      # The receipt and dispute owners serialize their changes on this Purchase.
      # Recheck the exact collection before the first close, preserving an
      # already committed close as historical operational evidence.
      with {:ok, true} <- FixtureDisputes.refund_clear?(refund.payment_id),
           {:ok, closed} <-
             Ash.update(decision, %{closed_at: DateTime.utc_now()},
               action: :close,
               authorize?: false
             ),
           {:ok, _} <- evidence(closed, authority, :fixture_commercial_correction_closed),
           :ok <- checkpoint(:closed) do
        {:ok, closed}
      else
        _ -> @unavailable
      end
    end
  end

  defp finish_action(_, _, _, _), do: @unavailable

  def latest_locked(case_id) do
    with true <- Ash.DataLayer.in_transaction?(Purchase),
         {:ok, latest} <-
           FixtureCommercialDecision
           |> Ash.Query.filter(purchase_id == ^case_id)
           |> Ash.Query.sort(id: :desc)
           |> Ash.Query.limit(1)
           |> Ash.read_one(authorize?: false) do
      {:ok, latest && Map.take(latest, [:id, :state, :allocation, :amount_minor, :closed_at])}
    end
  end

  @open_limit 25
  @settled_limit 5
  @listed [:id, :state, :allocation, :amount_minor, :expires_at, :closed_at, :refund_id]

  # Open decisions are paged newest first. `before` continues the page after
  # an older cursor, so older open decisions stay reachable without finishing
  # newer ones. `focus` keeps the decision an operator just acted on visible
  # whatever its position. Both references are confined to this case.
  def listed_locked(case_id, listing \\ %{}) do
    with true <- Ash.DataLayer.in_transaction?(Purchase),
         {:ok, before} <- reference(listing[:before]),
         {:ok, focus} <- reference(listing[:focus]),
         {:ok, total} <- open_count(case_id),
         {:ok, open} <- decisions(case_id, :open, @open_limit + 1, before),
         {:ok, settled} <- settled(case_id, before),
         page = Enum.take(open, @open_limit),
         {:ok, focused} <- focused(case_id, focus, page ++ settled),
         {:ok, listed} <- with_refund_facts(case_id, page ++ settled ++ focused) do
      {:ok,
       %{
         decisions: listed,
         focus_decision_id: focus,
         open_decisions: total,
         listed_open_decisions: length(page) + Enum.count(focused, &open?/1),
         older_open_before: if(length(open) > @open_limit, do: List.last(page).id),
         newer_open_decisions?: not is_nil(before)
       }}
    end
  end

  defp open?(%{state: state}) when state in [:proposed, :approved], do: true
  defp open?(%{state: :applied, closed_at: nil}), do: true
  defp open?(_), do: false

  defp reference(nil), do: {:ok, nil}
  defp reference(id), do: Ecto.UUID.cast(id)

  defp open_count(case_id) do
    FixtureCommercialDecision
    |> Ash.Query.filter(purchase_id == ^case_id)
    |> listed_filter(:open)
    |> Ash.count(authorize?: false)
  end

  # Recently finished decisions belong to the first page only.
  defp settled(_case_id, before) when is_binary(before), do: {:ok, []}
  defp settled(case_id, nil), do: decisions(case_id, :settled, @settled_limit, nil)

  defp focused(_case_id, nil, _listed), do: {:ok, []}

  defp focused(case_id, focus, listed) do
    if Enum.any?(listed, &(&1.id == focus)) do
      {:ok, []}
    else
      FixtureCommercialDecision
      |> Ash.Query.filter(purchase_id == ^case_id and id == ^focus)
      |> Ash.read(authorize?: false)
      |> listed_rows()
    end
  end

  defp decisions(case_id, kind, limit, before) do
    FixtureCommercialDecision
    |> Ash.Query.filter(purchase_id == ^case_id)
    |> listed_filter(kind)
    |> older_than(before)
    |> Ash.Query.sort(id: :desc)
    |> Ash.Query.limit(limit)
    |> Ash.read(authorize?: false)
    |> listed_rows()
  end

  # Decision ids are UUIDv7, so id order is creation order.
  defp older_than(query, nil), do: query
  defp older_than(query, before), do: Ash.Query.filter(query, id < ^before)

  defp listed_rows({:ok, rows}), do: {:ok, Enum.map(rows, &Map.take(&1, @listed))}
  defp listed_rows(error), do: error

  # An applied decision reports its own refund's owner facts: refund state,
  # whether the entitlement consequence has been acknowledged, and closure.
  defp with_refund_facts(case_id, listed) do
    refund_ids = listed |> Enum.map(& &1.refund_id) |> Enum.reject(&is_nil/1)

    with {:ok, refunds} <- refunds(case_id, refund_ids) do
      {:ok, Enum.map(listed, &refund_facts(&1, refunds))}
    end
  end

  defp refunds(_case_id, []), do: {:ok, %{}}

  defp refunds(case_id, ids) do
    FixtureRefund
    |> Ash.Query.filter(purchase_id == ^case_id and id in ^ids)
    |> Ash.read(authorize?: false)
    |> case do
      {:ok, rows} -> {:ok, Map.new(rows, &{&1.id, &1})}
      error -> error
    end
  end

  defp refund_facts(%{refund_id: nil} = decision, _refunds), do: Map.delete(decision, :refund_id)

  defp refund_facts(%{refund_id: id} = decision, refunds) do
    facts =
      case refunds do
        %{^id => refund} ->
          %{refund_state: refund_state(refund.state), consequence: consequence(refund)}

        _ ->
          %{refund_state: :unavailable, consequence: :unavailable}
      end

    decision |> Map.delete(:refund_id) |> Map.merge(facts)
  end

  defp refund_state(state) when state in [:owed, :processed], do: state
  defp refund_state(_), do: :unresolved

  defp consequence(%{allocation: :excess}), do: :not_required
  defp consequence(%{acknowledged_at: %DateTime{}}), do: :acknowledged
  defp consequence(%{state: :processed}), do: :awaiting
  defp consequence(_), do: :not_due

  defp listed_filter(query, :open),
    do:
      Ash.Query.filter(
        query,
        state in [:proposed, :approved] or (state == :applied and is_nil(closed_at))
      )

  defp listed_filter(query, :settled),
    do:
      Ash.Query.filter(
        query,
        state in [:rejected, :withdrawn, :expired, :invalidated] or
          (state == :applied and not is_nil(closed_at))
      )

  defp record_review(:approve, decision, purchase, authority) do
    with {:ok, digest} <- binding(purchase, decision),
         true <- decision.binding == digest do
      now = now()

      expiry =
        Enum.min(
          [
            DateTime.add(now, @approval_max_seconds, :second),
            authority.grant.expires_at,
            authority.session.expires_at,
            authority.session.idle_expires_at,
            authority.session.step_up_expires_at
          ],
          DateTime
        )

      review = %{
        "reviewer_id" => authority.actor.id,
        "session_id" => authority.session.id,
        "grant_id" => authority.grant.id,
        "grant_version" => authority.grant.version,
        "mfa_version" => authority.actor.mfa_version,
        "security_version" => authority.actor.security_version
      }

      if DateTime.before?(now, expiry) do
        Ash.update(decision, %{review: review, approved_at: now, expires_at: expiry},
          action: :approve,
          authorize?: false
        )
      else
        @unavailable
      end
    else
      _ -> @unavailable
    end
  end

  defp record_review(:reject, decision, _purchase, _authority),
    do: Ash.update(decision, %{}, action: :reject, authorize?: false)

  defp consume_current(decision, purchase, authority, checker_id) do
    checker = Map.fetch!(authority.accounts, checker_id)

    cond do
      not DateTime.before?(now(), decision.expires_at) ->
        invalidate(decision, authority, :expired)

      not valid_checker?(decision, purchase, checker) ->
        invalidate(decision, authority, :invalidated)

      true ->
        apply_bound(decision, purchase, authority)
    end
  end

  defp valid_checker?(decision, purchase, checker) do
    case PrivilegedAccess.authorize_recorded_locked(
           decision.review,
           purchase.payer_id,
           :commercial_case,
           checker
         ) do
      {:ok,
       %{
         grant: %{scope: :finance_correct_approve, commercial_case_id: id},
         session: %{state: :active}
       }} ->
        id == purchase.id and checker.id != decision.maker_id

      _ ->
        false
    end
  end

  defp apply_bound(decision, purchase, authority) do
    with :ok <- require_purpose(purchase),
         {:ok, digest} <- binding(purchase, decision),
         true <- decision.binding == digest do
      with {:ok, refund} <- FixtureRefunds.commit_staff_refund_locked(purchase, decision),
           :ok <- checkpoint(:obligation_written),
           {:ok, applied} <-
             Ash.update(decision, %{refund_id: refund.id}, action: :consume, authorize?: false),
           {:ok, _} <- evidence(applied, authority, :fixture_commercial_correction_applied) do
        {:ok, applied}
      else
        _ -> @unavailable
      end
    else
      _ -> invalidate(decision, authority, :invalidated)
    end
  end

  defp invalidate(decision, authority, state) do
    with {:ok, invalidated} <-
           Ash.update(decision, %{state: state}, action: :invalidate, authorize?: false),
         {:ok, _} <- evidence(invalidated, authority, :fixture_commercial_correction_invalidated) do
      :denied
    else
      _ -> @unavailable
    end
  end

  defp binding(purchase, %{reason: reason, allocation: allocation} = request) do
    with {:ok, fields, terms, existing} <- FixtureRefunds.staff_binding_locked(purchase, request),
         :ok <- require_lawful_basis(purchase, terms, reason, allocation) do
      bound =
        {:fixture_commercial_correction, :fp002_v040, fields, terms, reason,
         existing && existing.id}

      {:ok, :crypto.hash(:sha256, :erlang.term_to_binary(bound, [:deterministic]))}
    else
      _ -> @unavailable
    end
  end

  defp binding(_, _), do: @unavailable

  defp require_lawful_basis(_, _, :verified_excess, :excess), do: :ok

  defp require_lawful_basis(purchase, terms, :unused_component, component)
       when component in [:plan, :assessment] do
    with {:ok, %{rights: rights}} <-
           Entitlements.fixture_commercial_right_status_locked(
             purchase.id,
             purchase.recipient_id,
             Map.keys(terms.components)
           ),
         state when state in [:held_unconsumed, :available_unused] <- Map.get(rights, component) do
      :ok
    else
      _ -> @unavailable
    end
  end

  defp require_lawful_basis(_, _, _, _), do: @unavailable

  defp lock_decision(id) do
    # Known-source refund, dispute and entitlement paths already arbitrate on
    # Purchase. Order the proposal lock and all subsequent authority checks
    # inside that same purchase transaction.
    with {:ok, id} <- Ecto.UUID.cast(id),
         {:ok, %FixtureCommercialDecision{purchase_id: purchase_id}} <-
           Ash.get(FixtureCommercialDecision, id, authorize?: false),
         {:ok, %Purchase{} = purchase} <- FixtureCorrectionSource.lock_purchase(purchase_id),
         {:ok, %FixtureCommercialDecision{} = decision} <-
           Ash.get(FixtureCommercialDecision, id, authorize?: false) do
      {:ok, decision, purchase}
    else
      _ -> @unavailable
    end
  end

  defp authorize(credentials, grant_id, purchase, scope, additional \\ []) do
    FixtureCommercialGrants.authorize_locked(
      credentials,
      grant_id,
      purchase.payer_id,
      purchase.id,
      scope,
      [purchase.recipient_id | additional]
    )
  end

  defp require_purpose(purchase) do
    with :ok <- OfferAdmission.current_parties_privacy(purchase) do
      FixtureCommercialPurposes.require_current_locked(purchase.payer_id, purchase.id)
    end
  end

  defp evidence_type(:approve), do: :fixture_commercial_correction_approved
  defp evidence_type(:reject), do: :fixture_commercial_correction_rejected

  defp evidence(decision, authority, event, operation_id \\ nil) do
    Audit.establish_identity_security_obligation(%{
      source_operation_id: operation_id || decision.id,
      source_occurred_at: DateTime.utc_now(),
      evidence_type: event,
      actor_id: authority.actor.id,
      target_id: authority.target.id,
      grant_id: authority.grant.id,
      session_id: authority.session.id,
      case_id: decision.purchase_id,
      commercial_context: commercial_context(decision, authority),
      outcome:
        if(event == :fixture_commercial_correction_invalidated, do: :denied, else: :succeeded)
    })
  end

  defp commercial_context(decision, authority) do
    context = %{
      "decision_id" => decision.id,
      "decision_state" => Atom.to_string(decision.state),
      "payment_id" => decision.payment_id,
      "binding" => Base.encode16(decision.binding, case: :lower),
      "reason" => Atom.to_string(decision.reason),
      "role" => Atom.to_string(authority.grant.role),
      "scope" => Atom.to_string(authority.grant.scope),
      "approval_grant_id" => authority.grant.approval_grant_id,
      "checker_grant_id" => decision.review && decision.review["grant_id"],
      "refund_id" => decision.refund_id,
      "policy" => "fp002_v040",
      "purpose" => "commercial_case"
    }

    Map.reject(context, fn {_, value} -> is_nil(value) end)
  end

  defp run(credentials, id, grant_id, intent, operation) do
    with false <- Ash.DataLayer.in_transaction?(Purchase),
         :ok <- answer_fault(:before_commit),
         {:ok, {:ok, decision}} <- FixtureCorrectionSource.transact(operation),
         :ok <- answer_fault(:after_commit) do
      {:ok, Map.take(decision, [:id, :state, :expires_at, :refund_id, :closed_at])}
    else
      {:ok, :denied} -> @unavailable
      _ -> deny(credentials, id, grant_id, intent)
    end
  end

  defp deny(credentials, id, grant_id, intent) do
    Audit.FixtureCommercialDenials.record(credentials, id, grant_id, intent)
    @unavailable
  end

  defp checkpoint(stage) do
    :telemetry.execute(
      [:new_you, :commerce, :fixture_commercial_decision, :checkpoint],
      %{count: 1},
      %{stage: stage}
    )
  end

  defp now, do: Process.get({__MODULE__, :clock}, DateTime.utc_now())

  # A proof can make an owner call raise before its transaction or after its
  # commit, the way a dropped connection would leave the caller without an answer.
  defp answer_fault(stage) do
    if Process.get({__MODULE__, :answer_fault}) == stage,
      do: raise("fixture owner answer fault"),
      else: :ok
  end
end
