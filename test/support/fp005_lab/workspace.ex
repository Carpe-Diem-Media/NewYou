defmodule FP005Lab.Workspace do
  @moduledoc """
  Single-purchase disposable scenario. Every command locks its workspace before
  rechecking the source. FP-004 locks Health before Protocol. The receipt and
  LAB entitlement consequence commit with the library, never to native commerce.
  """
  alias FP005Lab.{
    WorkspaceStore,
    EditorialWorkflow,
    Generation,
    FoodSource,
    Nutrition,
    Catalogue,
    Lifecycle,
    Receipt,
    Demo,
    ContentCompatibility
  }

  alias NewYou.Commerce.SyntheticCorrections
  alias NewYou.FP004Lab
  alias NewYou.FP004Lab.Protocol

  def open(%{correction: nil} = ctx), do: open_fixture(ctx, :required, nil)

  def open(%{correction: %{signature: signature}} = ctx)
      when is_binary(signature) and byte_size(signature) > 0 do
    open_fixture(ctx, nil, :crypto.hash(:sha256, signature))
  end

  def open(_), do: {:error, :denied}

  defp open_fixture(ctx, assessment, correction_digest) do
    workflow = EditorialWorkflow.new(ctx.purchase_id)

    WorkspaceStore.open(ctx, %{
      purchase_id: ctx.purchase_id,
      scope: ctx.scope,
      owner: ctx.owner,
      assessment: assessment,
      editorial: %{workflow.editorial | actors: ctx.staff},
      titles: workflow.titles,
      status: :intake,
      draft: nil,
      reviews: [],
      answer: nil,
      locale: :en,
      editor_locale: :en,
      unit: :kj,
      lifecycle: nil,
      decision: nil,
      protocol_version: 1,
      review_intent: Ecto.UUID.generate(),
      excluded: [],
      meals: 3,
      food_pins: nil,
      food_approvals: nil,
      superseded: [],
      basis: nil,
      entitlement: :held,
      request: nil,
      facts: [],
      generation: Generation.new(),
      refund: nil,
      correction_digest: correction_digest,
      election:
        FP005Lab.EarlyElection.new(
          ctx.grant,
          {:plan_allocation, :zar, ctx.plan_amount}
        ),
      menus: %{},
      history: [],
      credit: nil,
      changed_event: nil,
      corrected: false,
      generated_at: nil
    })
  end

  # The harness supplies the recipient workspace. Only Commerce authenticates
  # the separate requester against the original purchase.
  def request_bundle_refund(ctx, version, credentials) when is_integer(version) do
    WorkspaceStore.run(ctx, version, fn s, _ ->
      with true <- is_map(s.assessment),
           {:ok, :verified} <-
             NewYou.Commerce.fixture_purchase_payment_status(credentials, s.purchase_id) do
        apply_command(s, ctx, "refund", %{})
      else
        _ -> {:error, :denied}
      end
    end)
    |> case do
      # Commerce can roll back the shared transaction before the callback returns.
      {:error, :purchase_unavailable} -> {:error, :denied}
      result -> result
    end
  end

  def request_bundle_refund(_, _, _), do: {:error, :denied}

  # A hosted Bundle uses its own acknowledged Plan refund. Never send its
  # payment to the older Plan-only correction fixture.
  def settle(%{correction: nil} = ctx, version) when is_integer(version) do
    WorkspaceStore.commerce(ctx, version, fn
      %{status: :refund_pending, entitlement: :held} = s, _ ->
        with {:ok, source} <- NewYou.Commerce.locked_hosted_component_source(ctx.grant),
             true <- source.purchase_id == s.purchase_id,
             {:ok, %{acknowledged_at: %DateTime{}, amount_minor: amount, id: id}}
             when amount == s.refund.amount_minor <-
               NewYou.Commerce.FixtureRefunds.processed_component_refund(source, :plan),
             {:ok, :closed} <- NewYou.FP004Lab.HeldRight.observe(ctx.session, ctx.grant) do
          {:ok,
           %{s | status: :refunded, entitlement: :closed, refund: Map.put(s.refund, :effect, id)}}
        else
          _ -> {:error, :unavailable}
        end

      _, _ ->
        {:error, :denied}
    end)
  end

  # The Commerce fixture requires its own commit before Entitlements delivery.
  # Retry after a lost reply resumes the same effect without a second correction.
  def settle(ctx, version) when is_integer(version) do
    with {:ok, prepared} <-
           WorkspaceStore.commerce(ctx, version, fn s, _ -> prepare_settlement(s, ctx) end) do
      confirm_settlement(ctx, prepared)
    end
  end

  def settle(_, _), do: {:error, :denied}

  defp prepare_settlement(%{status: status, entitlement: :held} = s, ctx)
       when status in [:refund_pending, :settling] and
              ctx.correction.fields.purchase_id == s.purchase_id and
              ctx.correction.fields.source_id == s.purchase_id and
              ctx.grant == s.refund.grant do
    if status == :settling, do: {:ok, s}, else: record_correction(s, ctx.correction)
  end

  defp prepare_settlement(_, _), do: {:error, :denied}

  defp record_correction(s, correction) do
    case SyntheticCorrections.observe_correction(correction) do
      {:ok, %{kind: :component_end, component: :plan, id: id, amount_minor: amount}}
      when amount == s.refund.amount_minor ->
        {:ok, %{s | status: :settling, refund: Map.put(s.refund, :effect, id)}}

      _ ->
        {:error, :unavailable}
    end
  end

  defp confirm_settlement(ctx, prepared) do
    with {:ok, id} <- WorkspaceStore.commerce(ctx, :read, fn s, _ -> {:ok, s.refund.effect} end),
         # Only the fixture can interrupt delivery. Request parameters never enter ctx.
         false <- Map.get(ctx, :interrupt_after_prepare, false),
         {:ok, %{acknowledged_at: at}} when not is_nil(at) <- SyntheticCorrections.deliver(id),
         {:ok, _} = result <- close_refund(ctx, prepared, id) do
      result
    else
      _ -> {:error, :delivery_unavailable}
    end
  end

  defp close_refund(ctx, prepared, id) do
    WorkspaceStore.commerce(ctx, prepared, fn
      %{status: :settling, refund: %{effect: ^id}} = s, _ ->
        {:ok, %{s | status: :refunded, entitlement: :closed}}

      _, _ ->
        {:error, :stale}
    end)
  end

  # Synthetic per-purchase counts only. No entry value or subject leaves this projection.
  def usage(ctx) do
    WorkspaceStore.run(ctx, :read, fn s, _ ->
      with true <- s.status in [:delivered, :active, :paused],
           :ok <- eligible(s, ctx, :purchased) do
        FP005Lab.Evidence.export(s.facts, true, &counts/1)
      end
    end)
  end

  defp counts(report) do
    {:ok,
     %{
       definition: report.definition,
       numerator: report.numerator,
       denominator: report.denominator,
       attempts: length(report.attempts),
       deliveries: length(report.delivered),
       actions: length(report.actions)
     }}
  end

  defp fact(kind, request, id), do: %{kind: kind, request: request, id: id, day: Date.utc_today()}

  @doc "Recovers the original receipt after a lost reply, subject to current access."
  @spec recover(map(), String.t()) :: {:ok, map()} | {:error, atom()}
  def recover(ctx, request) do
    WorkspaceStore.run(ctx, :read, fn
      %{request: ^request, entitlement: {:consumed, id}} = s, _
      when s.status in [:delivered, :active, :paused] ->
        with :ok <- eligible(s, ctx, :purchased) do
          {:ok, %{request_id: request, receipt_id: id, plan: List.last(s.history)}}
        end

      _, _ ->
        {:error, :denied}
    end)
  end

  def view(ctx, :safety) do
    WorkspaceStore.run(ctx, :read, fn s, v ->
      if s.editorial.actors.safety == ctx.staff.safety do
        {:ok,
         %{
           role: :safety,
           version: v,
           locale: s.editor_locale,
           message: nil,
           pending: s.status == :professional_review
         }}
      else
        {:error, :denied}
      end
    end)
  end

  def view(ctx, :commerce) do
    WorkspaceStore.commerce(ctx, :read, fn s, v ->
      {:ok,
       %{
         role: :commerce,
         version: v,
         locale: :en,
         status: if(s.refund, do: s.status, else: :none),
         message: nil
       }}
    end)
  end

  def view(ctx, :participant) do
    WorkspaceStore.run(ctx, :read, fn s, v ->
      base = %{
        role: :participant,
        bundle: not is_nil(s.assessment),
        request: s.request,
        draft: nil,
        version: v,
        locale: s.locale,
        unit: s.unit,
        status: s.status,
        published: s.editorial.current != nil,
        deadline: s.election.window && elem(s.election.window, 1),
        corrected: s.corrected,
        days: [],
        entries: 0,
        history_count: 0,
        message: nil,
        safety_update: false,
        credit: nil
      }

      cond do
        s.status in [:intake, :incomplete] and not is_nil(s.draft) ->
          resume_draft(base, s, ctx)

        is_nil(s.lifecycle) or s.status == :safety_hold ->
          {:ok, base}

        eligible(s, ctx, :purchased) == :ok ->
          {:ok, participant_plan(base, s)}

        true ->
          {:ok, Map.put(%{base | status: :withdrawn}, :repair, repairable?(s))}
      end
    end)
  end

  def view(ctx, role) when role in [:editor, :reviewer, :publisher] do
    WorkspaceStore.run(ctx, :read, fn s, v ->
      if s.editorial.actors[role] == ctx.staff[role] do
        view = EditorialWorkflow.view(s, role, System.system_time(:second))
        {:ok, Map.merge(view, %{version: v, locale: s.editor_locale, message: nil})}
      else
        {:error, :denied}
      end
    end)
  end

  defp resume_draft(base, s, ctx) do
    with {:ok, basis} <- FP004Lab.fixture_basis(ctx.subject, ctx.health),
         true <- hash(basis) == s.basis do
      {:ok, %{base | draft: s.draft}}
    else
      _ -> {:error, :denied}
    end
  end

  # The purchased pin supplies the title after a later publication or withdrawal.
  defp participant_plan(base, s) do
    library = s.lifecycle.library
    edition = s.menus[s.lifecycle.continuity.current]
    menu = edition[s.unit]

    days =
      for d <- menu,
          do: %{
            day: d.day,
            meals: Enum.map(d.meals, & &1.name[s.locale]),
            methods: Enum.map(d.meals, & &1.method[s.locale]),
            portions: Enum.map(d.meals, &quantities(&1.portions, s.locale)),
            energy: d.energy.value
          }

    Map.merge(base, %{
      days: days,
      illustration: "data:image/svg+xml;base64," <> Base.encode64(s.editorial.media.bytes),
      shopping: quantities(edition.shopping, s.locale),
      checkins: library.entries |> Map.values() |> Enum.sort_by(& &1.id),
      entries: map_size(library.entries),
      title: s.titles[library.delivery.pin.shared][s.locale],
      previous: previous(s, s.locale),
      history_count: length(s.history),
      safety_update: s.protocol_version in [1, 2],
      credit: s.credit
    })
  end

  defp quantities(portions, locale) do
    Enum.map_join(portions, ", ", fn p -> "#{p.grams} g #{p[locale]}" end)
  end

  # Only the test clock can supply an instant. Browser parameters never set time.
  def expire(ctx, version, instant) do
    WorkspaceStore.run(ctx, version, fn
      %{status: :wellness} = s, _ ->
        case FP005Lab.EarlyElection.observe(s.election, ctx.grant, :prove_expiry, instant) do
          {:ok, %{obligation: {:refund_original_plan_allocation, _, _}} = election} ->
            refund(%{s | election: election}, ctx)

          _ ->
            {:error, :not_due}
        end

      _, _ ->
        {:error, :denied}
    end)
  end

  # Only the disposable worker harness can inject faults or reconcile a lost worker.
  # Browser requests cannot set an attempt outcome or reset a retry budget.
  def claim(ctx, version, id) when is_integer(version) do
    WorkspaceStore.run(ctx, version, fn s, _ ->
      with :ok <- eligible(s, ctx, :publication), do: Generation.start(s, id)
    end)
  end

  def finish_attempt(ctx, version, id, outcome)
      when is_integer(version) and
             outcome in [:compose, :unavailable, :interrupted, :invalid_fixture] do
    ctx = Map.put(ctx, :write_version, version + 1)

    case run_attempt(ctx, version, id, &execute(&1, ctx, outcome)) do
      {:error, reason}
      when reason in [:unavailable, :write_failed, :conflict, :invalid_delivery] ->
        reconcile_failure(ctx, version, id, reason)

      other ->
        other
    end
  end

  defp run_attempt(ctx, version, id, operation) do
    WorkspaceStore.run(ctx, version, fn s, _ ->
      if Generation.current?(s, id), do: operation.(s), else: {:error, :denied}
    end)
  end

  # The delivery transaction has ended. Re-lock the original version before
  # charging a failure: a committed delivery or refund has already advanced it.
  defp reconcile_failure(ctx, version, id, reason) do
    outcome = if reason in [:conflict, :invalid_delivery], do: :invariant, else: :unavailable

    with {:ok, _} <- run_attempt(ctx, version, id, &{:ok, Generation.finish(&1, outcome)}) do
      {:error, reason}
    end
  end

  def resume_generation(ctx, version, request) when is_integer(version) do
    WorkspaceStore.run(ctx, version, fn s, _ ->
      with :ok <- eligible(s, ctx, :publication), do: Generation.resume(s, request)
    end)
  end

  def command(ctx, :commerce, v, %{"action" => "settle"}) when is_integer(v), do: settle(ctx, v)

  def command(ctx, :participant, version, %{"action" => "generate"}) when is_integer(version) do
    id = Ecto.UUID.generate()
    write_ctx = Map.put(ctx, :write_version, version + 1)

    result =
      WorkspaceStore.run(ctx, version, fn s, _ ->
        with {:ok, started} <- Generation.start(s, id),
             do: execute(started, write_ctx, :compose)
      end)

    case result do
      {:error, reason}
      when reason in [:unavailable, :write_failed, :conflict, :invalid_delivery] ->
        reconcile_browser_failure(ctx, version, id, reason)

      other ->
        other
    end
  end

  def command(ctx, role, v, %{"action" => action} = params)
      when is_integer(v) and role in [:participant, :editor, :reviewer, :publisher, :safety] do
    WorkspaceStore.run(ctx, v, fn s, version ->
      # Older disposable snapshots acquire an intent inside the same atomic command.
      dispatch(
        role,
        action,
        Map.put_new_lazy(s, :review_intent, &Ecto.UUID.generate/0),
        Map.put(ctx, :write_version, version + 1),
        params
      )
    end)
  end

  def command(_, _, _, _), do: {:error, :invalid}

  # The failed delivery rolled back its new attempt. Recreate it only at the
  # same locked version and with current purchase and safety authority.
  defp reconcile_browser_failure(ctx, version, id, reason) do
    outcome = if reason in [:conflict, :invalid_delivery], do: :invariant, else: :unavailable

    reconcile = fn s, _ ->
      with :ok <- eligible(s, ctx, :publication),
           {:ok, started} <- Generation.start(s, id) do
        {:ok, Generation.finish(started, outcome)}
      end
    end

    with {:ok, _} <- WorkspaceStore.run(ctx, version, reconcile), do: {:error, reason}
  end

  defp dispatch(:participant, "switch_locale", s, _, _),
    do: {:ok, %{s | locale: toggle(s.locale)}}

  defp dispatch(:participant, "switch_unit", s, _, _),
    do: {:ok, %{s | unit: if(s.unit == :kj, do: :kcal, else: :kj)}}

  # A gift recipient can retain the Plan. Only the payer can request a refund.
  defp dispatch(:participant, action, %{assessment: assessment}, _, _)
       when not is_nil(assessment) and action in ["refund", "acknowledge"],
       do: {:error, :denied}

  defp dispatch(:participant, action, s, ctx, params), do: apply_command(s, ctx, action, params)

  defp dispatch(role, "switch_locale", s, ctx, _) do
    if s.editorial.actors[role] == ctx.staff[role],
      do: {:ok, %{s | editor_locale: toggle(s.editor_locale)}},
      else: {:error, :denied}
  end

  defp dispatch(:safety, "return_intake", s, ctx, _), do: FP005Lab.Intake.return_intake(s, ctx)

  defp dispatch(role, action, s, ctx, params) do
    actor = %{id: ctx.staff[role], role: role, scope: ctx.purchase_id}
    EditorialWorkflow.command(s, actor, action, params, System.system_time(:second))
  end

  defp previous(s, locale) do
    for key <- tl(s.history),
        FoodSource.retained?(s.menus[key].provenance.foods),
        EditorialWorkflow.available?(
          s,
          s.lifecycle.continuity.history[key].pin.shared,
          System.system_time(:second)
        ) do
      for day <- s.menus[key][s.unit], do: Enum.map_join(day.meals, ", ", & &1.name[locale])
    end
  end

  defp toggle(:en), do: :af
  defp toggle(:af), do: :en

  defp apply_command(%{status: status} = s, ctx, "intake", params)
       when status in [:intake, :incomplete],
       do: FP005Lab.Intake.submit(s, ctx, params)

  defp apply_command(%{status: status} = s, _, "revise", _)
       when status in [:ready, :invalidated, :unfulfillable, :generation_error, :delayed] do
    old =
      s
      |> Map.take([
        :status,
        :request,
        :basis,
        :decision,
        :excluded,
        :meals,
        :food_pins,
        :food_approvals
      ])
      |> pin_assessment(s.assessment)
      |> Map.put(:failures, s.generation.failures)

    {:ok, %{s | status: :intake, request: nil, superseded: [old | s.superseded]}}
  end

  # Health owns the new observation. Take its lock before Protocol, then
  # commit the referral, restriction and check-in in this same transaction.
  defp apply_command(
         %{status: :active, protocol_version: version} = s,
         ctx,
         "progress",
         %{"rating" => "concern"} = p
       )
       when version in [1, 2] do
    with true <- available?(s, :purchased),
         {:ok, held} <- apply_command(s, ctx, "safety_update", %{}),
         {:ok, %{outcome: :eligible_automated}} <-
           Protocol.current_locked(s.scope, s.owner, version, s.decision) do
      progress(held, ctx, p, held.changed_event)
    else
      _ -> {:error, :denied}
    end
  end

  defp apply_command(%{status: :active, protocol_version: version} = s, ctx, "safety_update", _)
       when version in [1, 2] do
    with {:ok, basis} <- FP004Lab.fixture_basis(ctx.subject, ctx.health),
         true <- hash(basis) == s.basis,
         {:ok, event} <-
           FP004Lab.write(ctx.subject, ctx.health, Demo.observation_input("synthetic-b")),
         {:ok, basis} <- FP004Lab.fixture_basis(ctx.subject, ctx.health),
         {:ok, life} <-
           Lifecycle.apply_action(s.lifecycle, :pause, %{plan: s.lifecycle.continuity.current}) do
      {:ok,
       %{
         s
         | status: :safety_hold,
           corrected: false,
           changed_event: event.id,
           basis: hash(basis),
           lifecycle: life
       }}
    end
  end

  defp apply_command(%{status: :safety_hold, corrected: false} = s, ctx, "correct_observation", _) do
    input =
      Map.merge(Demo.observation_input("synthetic-a"), %{
        kind: :correction,
        parent_id: s.changed_event
      })

    with {:ok, basis} <- FP004Lab.fixture_basis(ctx.subject, ctx.health),
         true <- hash(basis) == s.basis,
         {:ok, _} <- FP004Lab.write(ctx.subject, ctx.health, input),
         {:ok, updated} <- FP004Lab.fixture_basis(ctx.subject, ctx.health) do
      {:ok, %{s | basis: hash(updated), corrected: true}}
    end
  end

  defp apply_command(%{status: :safety_hold, corrected: false}, _, "recheck", _),
    do: {:error, :correction_required}

  # Every correction needs its own current TEST decision before manual resume.
  defp apply_command(%{status: :safety_hold} = s, ctx, "recheck", _) do
    with {:ok, basis} <- FP004Lab.fixture_basis(ctx.subject, ctx.health),
         true <- hash(basis) == s.basis,
         {:ok, events} <- FP004Lab.history(ctx.subject, ctx.health),
         %{kind: :correction, parent_id: parent, value: "synthetic-a"}
         when parent == s.changed_event <- List.last(events),
         {:ok, %{outcome: :eligible_automated} = d} <-
           Protocol.reassess_fixture(
             {ctx.subject, ctx.health},
             {s.scope, s.owner, s.protocol_version},
             {s.review_intent, s.decision, :a},
             :recover
           ) do
      {:ok,
       %{
         s
         | status: :paused,
           decision: d.id,
           protocol_version: d.version,
           review_intent: Ecto.UUID.generate()
       }}
    end
  end

  defp apply_command(%{status: :safety_hold}, _, _, _), do: {:error, :denied}

  defp apply_command(%{status: :wellness} = s, ctx, action, _)
       when action in ["retain", "refund", "acknowledge"] do
    event =
      case action do
        "acknowledge" -> {:notice, :authenticated_acknowledgement, true, true}
        "retain" -> {:elect, :retain}
        "refund" -> {:elect, :request_refund}
      end

    with {:ok, election} <-
           FP005Lab.EarlyElection.observe(
             s.election,
             ctx.grant,
             event,
             System.system_time(:second)
           ) do
      updated = %{s | election: election}

      case action do
        "acknowledge" -> {:ok, updated}
        "retain" -> {:ok, %{updated | status: :intake}}
        "refund" -> refund(updated, ctx)
      end
    end
  end

  defp apply_command(%{status: status, entitlement: :held} = s, ctx, "refund", _)
       when status in [
              :ready,
              :invalidated,
              :unfulfillable,
              :generation_error,
              :delayed,
              :generating
            ],
       do: refund(s, ctx)

  defp apply_command(%{lifecycle: life} = s, ctx, "repair", _) when not is_nil(life) do
    with :ok <- eligible_basis(s, ctx),
         {:ok, cut} <- repair_cut(s),
         {:ok, next, menus} <-
           compose(s, ctx, cut, hd(s.menus[life.continuity.current].kj).recipe),
         {:ok, repaired} <-
           Lifecycle.apply_action(life, :correct, %{
             predecessor: life.continuity.current,
             successor: next,
             allowed: true
           }) do
      repaired = put_in(repaired.continuity.status, s.status)

      {:ok,
       %{
         s
         | lifecycle: repaired,
           menus: Map.put(s.menus, next.plan, menus),
           history: [next.plan | s.history]
       }}
    end
  end

  defp apply_command(%{lifecycle: life} = s, ctx, action, p) when not is_nil(life) do
    source =
      if action in ["activate", "progress", "pause", "resume"], do: :purchased, else: :publication

    with :ok <- eligible(s, ctx, source) do
      transition(s, ctx, action, p)
    end
  end

  defp apply_command(_, _, _, _), do: {:error, :denied}

  defp execute(s, _, outcome) when outcome in [:interrupted, :unavailable],
    do: {:ok, Generation.finish(s, outcome)}

  defp execute(s, ctx, outcome) do
    with :ok <- eligible(s, ctx, :publication),
         :ok <- Generation.check_publication(s) do
      input = if outcome == :invalid_fixture, do: %{s | meals: 0}, else: s

      case compose(input, ctx, s.editorial.current, :catalogue_default, :request) do
        {:ok, delivery, menus} ->
          deliver(s, ctx, delivery, menus)

        {:error, :unavailable} ->
          {:ok, Generation.finish(s, :unavailable)}

        {:error, :invalidated} ->
          {:ok, Generation.finish(s, :invalidated)}

        {:error, :infeasible} ->
          {:ok, Generation.finish(s, :unfulfillable)}

        {:error, _} ->
          {:ok, Generation.finish(s, :invariant)}
      end
    end
  end

  defp deliver(s, ctx, delivery, menus) do
    with {:ok, id} <-
           Receipt.record(
             {ctx.subject, ctx.health.right, ctx.grant, s.decision,
              hash({s.request, s.basis, delivery.plan})}
           ),
         {:ok, life} <- Lifecycle.new(Map.put(delivery, :receipt_id, id)),
         :ok <- NewYou.Entitlements.LabFulfilment.consume(ctx, s, id, delivery.plan) do
      {:ok,
       %{
         Generation.finish(s, :delivered)
         | generated_at: System.system_time(:second),
           facts: [
             Map.put(fact(:delivery, s.request, id), :version, ctx.write_version) | s.facts
           ],
           lifecycle: life,
           entitlement: {:consumed, id},
           menus: %{delivery.plan => menus},
           history: [delivery.plan]
       }}
    end
  end

  defp refund(%{status: :generating} = s, ctx), do: refund(Generation.finish(s, :cancelled), ctx)

  defp refund(s, ctx) do
    {:plan_allocation, :zar, amount} = s.election.allocation

    {:ok,
     %{
       s
       | status: :refund_pending,
         refund: %{
           id: Ecto.UUID.generate(),
           grant: ctx.grant,
           component: :plan,
           amount_minor: amount,
           correction_digest: s.correction_digest,
           currency: :zar
         }
     }}
  end

  defp repairable?(s), do: match?({:ok, _}, repair_cut(s))

  defp repair_cut(s) do
    EditorialWorkflow.repair_cut(
      s,
      s.lifecycle.library.delivery.pin.shared,
      System.system_time(:second)
    )
  end

  defp available?(s, :purchased), do: not is_nil(s.lifecycle) and retained?(s)

  defp available?(s, :publication) do
    match?({:ok, _}, ContentCompatibility.pin(s.editorial.current)) and
      EditorialWorkflow.available?(s, s.editorial.current.shared, System.system_time(:second)) and
      retained?(s)
  end

  defp eligible(s, ctx, source) do
    with :ok <- eligible_basis(s, ctx) do
      if available?(s, source), do: :ok, else: {:error, :denied}
    end
  end

  defp eligible_basis(s, ctx) do
    with :ok <- FP005Lab.Intake.current_assessment(s, ctx),
         {:ok, basis} <- FP004Lab.fixture_basis(ctx.subject, ctx.health),
         true <- hash(basis) == s.basis,
         {:ok, %{outcome: :eligible_automated}} <-
           Protocol.current_locked(s.scope, s.owner, s.protocol_version, s.decision) do
      :ok
    else
      _ -> {:error, :denied}
    end
  end

  defp retained?(%{lifecycle: nil}), do: true

  defp retained?(s) do
    pin = s.lifecycle.library.delivery.pin

    FoodSource.retained?(s.menus[s.lifecycle.continuity.current].provenance.foods) and
      EditorialWorkflow.available?(s, pin.shared, System.system_time(:second)) and
      ContentCompatibility.pin(s.editorial.cuts[pin.shared]) == {:ok, pin}
  end

  defp compose(s, ctx, cut, preferred, scope \\ :current_use) do
    input = Catalogue.for_edition(cut)
    # Initial generation uses the edition's existing, synthetic catalogue order.
    # Explicit correction/regeneration selections still use their original basis.
    input =
      if preferred == :catalogue_default,
        do: input,
        else: put_in(input.composition.preferred, [preferred])

    opts = %{unit: :kj, excluded_ingredients: s.excluded, meals: s.meals}

    with {:ok, foods, refusals} <- sources(s, scope),
         {:ok, kj} <- Nutrition.compose(input, opts, foods, refusals) do
      kcal = Nutrition.project(kj, :kcal)
      provenance = pin_assessment(kj.provenance, s.assessment)
      plan = hash({Catalogue.digest(provenance), kj.days, s.titles[kj.pin.shared]})

      delivery = %{
        subject: ctx.subject,
        right: ctx.health.right,
        plan: plan,
        pin: kj.pin,
        result: kj.result
      }

      {:ok, delivery,
       %{kj: kj.days, kcal: kcal.days, shopping: kj.shopping, provenance: provenance}}
    end
  end

  defp pin_assessment(provenance, nil), do: provenance

  defp pin_assessment(provenance, assessment),
    do: Map.put(provenance, :assessment, Map.take(assessment, [:attempt, :method, :revision]))

  defp sources(s, :request) do
    FoodSource.generation_inputs(s.food_pins, Map.get(s, :food_approvals) || %{})
  end

  defp sources(s, :current_use) do
    with {:ok, foods} <- FoodSource.resolve(s.food_pins), do: {:ok, foods, %{}}
  end

  defp transition(s, ctx, "progress", %{"rating" => rating} = input)
       when rating in ["good", "hard"] and s.status in [:active, :paused] do
    progress(s, ctx, input, nil)
  end

  defp transition(s, _, action, _) when action in ["activate", "pause", "resume"] do
    kind = Map.fetch!(%{"activate" => :activate, "pause" => :pause, "resume" => :resume}, action)

    with {:ok, life} <-
           Lifecycle.apply_action(s.lifecycle, kind, %{
             plan: s.lifecycle.continuity.current,
             allowed: true,
             safety: true
           }) do
      {:ok, %{s | lifecycle: life, status: life.continuity.status}}
    end
  end

  # Explicit synthetic reassessment observation. No live materiality decision.
  defp transition(%{credit: nil} = s, _, "reassess", _) do
    q = %{
      included_credit: true,
      digital: true,
      materially_different: true,
      selected: true,
      original_at: s.generated_at,
      completed_at: System.system_time(:second)
    }

    {:ok, %{s | credit: %{id: Ecto.UUID.generate(), qualification: q}}}
  end

  defp transition(%{credit: %{id: id, qualification: q}} = s, ctx, "regenerate", _) do
    with {:ok, life} <-
           Lifecycle.apply_action(s.lifecycle, :reserve_credit, %{
             id: id,
             qualification: Map.put(q, :requested_at, System.system_time(:second))
           }),
         {:ok, next, menus} <- compose(s, ctx, s.editorial.current, "recipe-b"),
         {:ok, life} <-
           Lifecycle.apply_action(life, :deliver_credit, %{id: id, successor: next, allowed: true}) do
      {:ok,
       %{
         s
         | lifecycle: life,
           status: life.continuity.status,
           credit: :used,
           menus: Map.put(s.menus, next.plan, menus),
           history: [next.plan | s.history]
       }}
    end
  end

  defp transition(_, _, _, _), do: {:error, :denied}

  defp progress_period(input) do
    case Map.get(input, "period", "daily") do
      "weekly" -> {:weekly, Date.beginning_of_week(Date.utc_today())}
      "daily" -> {:daily, Date.utc_today()}
      _ -> {:invalid, Date.utc_today()}
    end
  end

  defp progress(s, ctx, %{"rating" => rating} = input, referral) do
    {period, day} = progress_period(input)
    plan = Base.url_encode64(s.lifecycle.continuity.current, padding: false)
    id = if referral, do: "referral:#{referral}", else: plan
    entry = %{id: "#{id}:#{period}:#{Date.to_iso8601(day)}", period: period, value: rating}
    entry = if referral, do: Map.put(entry, :health_fact, referral), else: entry

    delivery_plan = s.lifecycle.library.delivery.plan

    owner = fn
      {{:progress, subject, right, ^delivery_plan, entry_id}, ^period, ^rating, ^referral}
      when subject == ctx.subject and right == ctx.health.right and entry_id == entry.id and
             not is_nil(referral) ->
        {:ok, referral}

      {{:progress, _, _, _, _}, _, _, nil} ->
        {:ok, nil}

      _ ->
        {:error, :referral_failed}
    end

    params = %{
      entry: entry,
      actor: ctx.subject,
      authority: %{right: ctx.health.right, purpose: true, access: true},
      referral: owner
    }

    with {:ok, life} <- Lifecycle.apply_action(s.lifecycle, :progress, params) do
      facts =
        if life == s.lifecycle do
          s.facts
        else
          # A credit replacement has no initial receipt. Never borrow the consumed right's ID.
          action =
            Map.merge(fact(:action, s.request, Ecto.UUID.generate()), %{
              receipt_id: life.library.delivery[:receipt_id],
              version: ctx.write_version
            })

          [action | s.facts]
        end

      {:ok, %{s | lifecycle: life, facts: facts}}
    end
  end

  defp hash(value), do: :crypto.hash(:sha256, :erlang.term_to_binary(value, [:deterministic]))
end
