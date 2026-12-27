defmodule FP005Lab.Workspace do
  @moduledoc """
  Single-purchase disposable scenario. Every command locks its workspace before
  rechecking the source. FP-004 locks Health before Protocol. The receipt and
  LAB entitlement consequence commit with the library, never to native commerce.
  """
  alias FP005Lab.{
    WorkspaceStore,
    Editorial,
    Publication,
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

  def open(ctx) do
    WorkspaceStore.open(ctx, %{
      purchase_id: ctx.purchase_id,
      scope: ctx.scope,
      owner: ctx.owner,
      editorial: Editorial.example_state(),
      titles: %{"shared-1" => %{en: "Your week", af: "Jou week"}},
      status: :intake,
      locale: :en,
      editor_locale: :en,
      unit: :kj,
      lifecycle: nil,
      decision: nil,
      protocol_version: 1,
      excluded: [],
      superseded: [],
      basis: nil,
      entitlement: :held,
      request: nil,
      facts: [],
      refund: nil,
      election:
        FP005Lab.EarlyElection.new(
          ctx.grant,
          {:plan_allocation, :zar, ctx.correction.fields.amount_minor}
        ),
      menus: %{},
      history: [],
      credit: nil,
      changed_event: nil,
      corrected: false,
      generated_at: nil
    })
  end

  # The Commerce fixture requires its own commit before Entitlements delivery.
  # Retry after a lost reply resumes the same effect without a second correction.
  def settle(ctx, version) do
    with {:ok, prepared} <-
           WorkspaceStore.run(ctx, version, fn s, _ -> prepare_settlement(s, ctx) end) do
      confirm_settlement(ctx, prepared)
    end
  end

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
    with {:ok, id} <- WorkspaceStore.run(ctx, :read, fn s, _ -> {:ok, s.refund.effect} end),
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
    WorkspaceStore.run(ctx, prepared, fn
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

  @doc "TEST proof: open the current first day without recording participant use."
  def proof_first_day(ctx) do
    WorkspaceStore.run(ctx, :read, fn s, revision ->
      with :ok <- eligible(s, ctx, :purchased),
           {:ok, shown, occurrence} <- FP005Lab.FirstDayEvidence.inspect_source(s) do
        {:ok, %{shown: shown, occurrence: occurrence, revision: revision}}
      end
    end)
  end

  @doc "TEST proof only: an explicit first-day confirmation, not the existing Start plan command."
  def proof_confirm_first_day(ctx, shown) do
    case proof_first_day(ctx) do
      {:ok, %{shown: ^shown, occurrence: :unknown, revision: revision}} ->
        save_first_day(ctx, shown, revision)

      {:ok, %{shown: ^shown, occurrence: receipt}} ->
        {:ok, receipt}

      {:ok, _other} ->
        {:error, :unknown}

      error ->
        error
    end
  end

  defp save_first_day(ctx, shown, revision) do
    result =
      WorkspaceStore.run(ctx, revision, fn state, current ->
        with :ok <- eligible(state, ctx, :purchased) do
          FP005Lab.FirstDayEvidence.confirm(state, shown, current + 1)
        end
      end)

    # Only a committed occurrence from the same visible edition acknowledges a
    # save. A simultaneous first confirmation can win. Never retry a write into
    # a different edition or manufacture a receipt on a stale command.
    case result do
      {:ok, _committed_revision} -> read_first_day_receipt(ctx, shown)
      {:error, :stale} -> read_first_day_receipt(ctx, shown)
      other -> other
    end
  end

  defp read_first_day_receipt(ctx, shown) do
    case proof_first_day(ctx) do
      {:ok, %{shown: ^shown, occurrence: receipt}} when is_map(receipt) -> {:ok, receipt}
      {:ok, _} -> {:error, :unknown}
      error -> error
    end
  end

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

  def view(ctx, :commerce) do
    WorkspaceStore.run(ctx, :read, fn s, v ->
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
        request: s.request,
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
        is_nil(s.lifecycle) or s.status == :safety_hold -> {:ok, base}
        eligible(s, ctx, :purchased) == :ok -> {:ok, participant_plan(base, s)}
        true -> {:ok, %{base | status: :withdrawn}}
      end
    end)
  end

  def view(ctx, role) when role in [:editor, :reviewer, :publisher] do
    WorkspaceStore.run(ctx, :read, fn s, v ->
      {:ok,
       %{
         role: role,
         version: v,
         locale: s.editor_locale,
         revision: s.editorial.revision,
         published: s.editorial.current != nil,
         draft: s.titles[target(s)],
         message: nil
       }}
    end)
  end

  # The purchased pin supplies the title after a later publication or withdrawal.
  defp participant_plan(base, s) do
    library = s.lifecycle.library
    menu = s.menus[s.lifecycle.continuity.current][s.unit]

    days =
      for d <- menu,
          do: %{
            day: d.day,
            meals: Enum.map(d.meals, & &1.name[s.locale]),
            methods: Enum.map(d.meals, & &1.method[s.locale]),
            energy: d.energy.value
          }

    Map.merge(base, %{
      days: days,
      checkins: library.entries |> Map.values() |> Enum.sort_by(& &1.id),
      entries: map_size(library.entries),
      title: s.titles[library.delivery.pin.shared][s.locale],
      previous: previous(s, s.locale),
      history_count: length(s.history),
      safety_update: s.protocol_version == 1,
      credit: s.credit
    })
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

  def command(ctx, :commerce, v, %{"action" => "settle"}) when is_integer(v), do: settle(ctx, v)

  def command(ctx, role, v, %{"action" => action} = params)
      when is_integer(v) and role in [:participant, :editor, :reviewer, :publisher] do
    WorkspaceStore.run(ctx, v, fn s, version ->
      dispatch(role, action, s, Map.put(ctx, :write_version, version + 1), params)
    end)
  end

  def command(_, _, _, _), do: {:error, :invalid}

  defp dispatch(:participant, "switch_locale", s, _, _),
    do: {:ok, %{s | locale: toggle(s.locale)}}

  defp dispatch(:participant, "switch_unit", s, _, _),
    do: {:ok, %{s | unit: if(s.unit == :kj, do: :kcal, else: :kj)}}

  defp dispatch(:participant, action, s, ctx, params), do: apply_command(s, ctx, action, params)

  defp dispatch(_, "switch_locale", s, _, _),
    do: {:ok, %{s | editor_locale: toggle(s.editor_locale)}}

  defp dispatch(:editor, "save", s, _, params), do: edit(s, "save", params)

  defp dispatch(:reviewer, a, s, _, params) when a in ["approve_en", "approve_af"],
    do: edit(s, a, params)

  defp dispatch(:publisher, a, s, _, params) when a in ["publish", "withdraw"],
    do: edit(s, a, params)

  defp dispatch(_, _, _, _, _), do: {:error, :denied}

  defp previous(s, locale) do
    for key <- tl(s.history),
        s.lifecycle.continuity.history[key].pin == s.lifecycle.library.delivery.pin do
      for day <- s.menus[key][s.unit], do: Enum.map_join(day.meals, ", ", & &1.name[locale])
    end
  end

  defp toggle(:en), do: :af
  defp toggle(:af), do: :en
  defp target(s), do: "shared-#{s.editorial.revision}"
  defp actor(role), do: %{id: Atom.to_string(role), role: role, scope: "item"}

  defp edit(s, "save", %{"en" => en, "af" => af})
       when is_binary(en) and is_binary(af) and byte_size(en) <= 120 and byte_size(af) <= 120 do
    rev = s.editorial.revision + 1
    key = "shared-#{rev}"

    with true <- String.trim(en) != "" and String.trim(af) != "",
         {:ok, draft} <- Publication.save(s.editorial, rev - 1, actor(:editor)),
         {:ok, cut} <- Publication.cut(draft, rev, key, "en-#{rev}", "af-#{rev}", actor(:editor)) do
      {:ok, %{s | editorial: cut, titles: Map.put(s.titles, key, %{en: en, af: af})}}
    else
      _ -> {:error, :invalid}
    end
  end

  defp edit(s, action, _) do
    current = s.editorial.current && s.editorial.current.shared

    result =
      case action do
        "approve_en" ->
          Publication.approve(s.editorial, target(s), :en, actor(:reviewer))

        "approve_af" ->
          Publication.approve(s.editorial, target(s), :af, actor(:reviewer))

        "publish" ->
          if target(s) == current or target(s) in Map.values(s.editorial.withdrawals),
            do: {:error, :stale},
            else:
              Publication.publish(s.editorial, %{
                target: target(s),
                predecessor: current,
                due: 0,
                now: 0,
                actor: actor(:publisher)
              })

        "withdraw" when not is_nil(current) ->
          Publication.withdraw(s.editorial, current, Ecto.UUID.generate(), actor(:publisher))

        _ ->
          {:error, :denied}
      end

    with {:ok, editorial} <- result, do: {:ok, %{s | editorial: editorial}}
  end

  defp apply_command(%{status: :intake} = s, ctx, "intake", %{"choice" => choice} = params)
       when choice in ["a", "b"] do
    excluded = Map.get(params, "exclude", "")
    kind = if choice == "a", do: :a, else: :b

    with true <- excluded in ["", "oats", "yogurt"],
         {:ok, _} <-
           FP004Lab.write(ctx.subject, ctx.health, Demo.observation_input("synthetic-" <> choice)),
         {:ok, basis} <- FP004Lab.fixture_basis(ctx.subject, ctx.health),
         {:ok, d} <-
           Protocol.evaluate(s.scope, s.owner, 1, kind, :not_requested, s.decision) do
      request = Ecto.UUID.generate()
      status = if d.outcome == :eligible_automated, do: :ready, else: :wellness

      {:ok,
       %{
         s
         | status: status,
           decision: d.id,
           excluded: if(excluded == "", do: [], else: [excluded]),
           basis: hash(basis),
           request: request,
           facts:
             if(status == :ready, do: [fact(:request, request, request) | s.facts], else: s.facts)
       }}
    end
  end

  defp apply_command(%{status: :ready} = s, _, "revise", _) do
    old = Map.take(s, [:request, :basis, :decision, :excluded])
    {:ok, %{s | status: :intake, request: nil, superseded: [old | s.superseded]}}
  end

  defp apply_command(%{status: :active, protocol_version: 1} = s, ctx, "safety_update", _) do
    with {:ok, basis} <- FP004Lab.fixture_basis(ctx.subject, ctx.health),
         true <- hash(basis) == s.basis,
         {:ok, event} <-
           FP004Lab.write(ctx.subject, ctx.health, Demo.observation_input("synthetic-b")),
         {:ok, basis} <- FP004Lab.fixture_basis(ctx.subject, ctx.health),
         {:ok, life} <-
           Lifecycle.apply_action(s.lifecycle, :pause, %{plan: s.lifecycle.continuity.current}) do
      {:ok,
       %{s | status: :safety_hold, changed_event: event.id, basis: hash(basis), lifecycle: life}}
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

  # A distinct second TEST protocol decision is needed before manual resume.
  defp apply_command(%{status: :safety_hold} = s, ctx, "recheck", _) do
    with {:ok, basis} <- FP004Lab.fixture_basis(ctx.subject, ctx.health),
         true <- hash(basis) == s.basis,
         {:ok, events} <- FP004Lab.history(ctx.subject, ctx.health),
         %{kind: :correction, parent_id: parent, value: "synthetic-a"}
         when parent == s.changed_event <- List.last(events),
         {:ok, _} <- Protocol.current_locked(s.scope, s.owner, 1, s.decision),
         :ok <-
           Protocol.approve(s.scope, s.owner, 2, DateTime.add(DateTime.utc_now(), 3600)),
         :ok <- Protocol.activate(s.scope, s.owner, 2),
         {:ok, %{outcome: :eligible_automated} = d} <-
           Protocol.evaluate(s.scope, s.owner, 2, :a, :not_requested) do
      {:ok, %{s | status: :paused, decision: d.id, protocol_version: 2}}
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

  defp apply_command(%{status: :ready, entitlement: :held} = s, ctx, "refund", _),
    do: refund(s, ctx)

  defp apply_command(%{status: :ready, entitlement: :held} = s, ctx, "generate", _) do
    with :ok <- eligible(s, ctx, :publication),
         {:ok, delivery, menus} <- compose(s, ctx, "recipe-a"),
         {:ok, id} <-
           Receipt.record(
             {ctx.subject, ctx.health.right, ctx.grant, s.decision,
              hash({s.request, s.basis, delivery.plan})}
           ),
         {:ok, life} <- Lifecycle.new(Map.put(delivery, :receipt_id, id)),
         :ok <- NewYou.Entitlements.LabFulfilment.consume(ctx, s, id, delivery.plan) do
      {:ok,
       %{
         s
         | status: :delivered,
           generated_at: System.system_time(:second),
           facts: [
             fact(:attempt, s.request, Ecto.UUID.generate()),
             Map.put(fact(:delivery, s.request, id), :version, ctx.write_version) | s.facts
           ],
           lifecycle: life,
           entitlement: {:consumed, id},
           menus: %{delivery.plan => menus},
           history: [delivery.plan]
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

  defp refund(s, ctx) do
    {:ok,
     %{
       s
       | status: :refund_pending,
         refund: %{
           id: Ecto.UUID.generate(),
           grant: ctx.grant,
           component: :plan,
           amount_minor: ctx.correction.fields.amount_minor,
           currency: :zar
         }
     }}
  end

  defp eligible(s, ctx, source) do
    with {:ok, basis} <- FP004Lab.fixture_basis(ctx.subject, ctx.health),
         true <- hash(basis) == s.basis,
         {:ok, %{outcome: :eligible_automated}} <-
           Protocol.current_locked(s.scope, s.owner, s.protocol_version, s.decision),
         true <- available?(s, source) do
      :ok
    else
      _ -> {:error, :denied}
    end
  end

  defp available?(s, :publication),
    do: match?({:ok, _}, ContentCompatibility.pin(s.editorial.current)) and retained?(s)

  defp available?(s, :purchased), do: not is_nil(s.lifecycle) and retained?(s)

  defp retained?(%{lifecycle: nil}), do: true

  defp retained?(s) do
    pin = s.lifecycle.library.delivery.pin

    pin.shared not in Map.values(s.editorial.withdrawals) and
      ContentCompatibility.pin(s.editorial.cuts[pin.shared]) == {:ok, pin}
  end

  defp compose(s, ctx, preferred) do
    input = Catalogue.example(s.editorial.current)
    input = put_in(input.composition.preferred, [preferred])

    with {:ok, kj} <- Nutrition.compose(input, %{unit: :kj, excluded_ingredients: s.excluded}),
         {:ok, kcal} <- Nutrition.compose(input, %{unit: :kcal, excluded_ingredients: s.excluded}) do
      plan = hash({kj.digest, kj.days, s.titles[kj.pin.shared]})

      delivery = %{
        subject: ctx.subject,
        right: ctx.health.right,
        plan: plan,
        pin: kj.pin,
        result: kj.result
      }

      {:ok, delivery, %{kj: kj.days, kcal: kcal.days}}
    end
  end

  defp transition(s, ctx, "progress", %{"rating" => rating} = input)
       when rating in ["good", "hard"] and s.status in [:active, :paused] do
    {period, day} =
      case Map.get(input, "period", "daily") do
        "weekly" -> {:weekly, Date.beginning_of_week(Date.utc_today())}
        "daily" -> {:daily, Date.utc_today()}
        _ -> {:invalid, Date.utc_today()}
      end

    entry = %{id: "#{period}:#{Date.to_iso8601(day)}", period: period, value: rating}

    params = %{
      entry: entry,
      actor: ctx.subject,
      authority: %{right: ctx.health.right, purpose: true, access: true},
      referral: :accepted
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
         {:ok, next, menus} <- compose(s, ctx, "recipe-b"),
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
  defp hash(value), do: :crypto.hash(:sha256, :erlang.term_to_binary(value, [:deterministic]))
end
