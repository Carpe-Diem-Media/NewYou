defmodule FP005Lab.Lifecycle do
  @moduledoc """
  Serializable test-only adapter for the existing continuity, library and
  remedy experiments. Owner decisions are supplied observations, not authority.
  """
  alias FP005Lab.{Continuity, Library, Remedy}

  def new(delivery) do
    with {:ok, continuity} <- Continuity.new(delivery),
         {:ok, library} <- Library.new(delivery) do
      {:ok, %{continuity: continuity, library: library, remedy: Remedy.new()}}
    end
  end

  def apply_action(state, :activate, %{plan: plan, allowed: allowed}),
    do: update(state, :continuity, Continuity.activate(state.continuity, plan, allowed))

  def apply_action(state, :pause, %{plan: plan}),
    do: update(state, :continuity, Continuity.pause(state.continuity, plan))

  def apply_action(state, :resume, %{plan: plan, safety: safety, allowed: allowed}),
    do: update(state, :continuity, Continuity.resume(state.continuity, plan, safety, allowed))

  def apply_action(state, :correct, %{predecessor: old, successor: new, allowed: allowed}),
    do: advance(state, Continuity.correct(state.continuity, old, new, allowed), new)

  def apply_action(state, :reserve_credit, %{id: id, qualification: q}),
    do: update(state, :continuity, Continuity.reserve_benefit(state.continuity, id, q))

  def apply_action(state, :fail_credit, %{id: id}),
    do: update(state, :continuity, Continuity.fail_benefit(state.continuity, id))

  def apply_action(state, :deliver_credit, %{id: id, successor: successor, allowed: allowed}),
    do:
      advance(
        state,
        Continuity.deliver_benefit(state.continuity, id, successor, allowed),
        successor
      )

  def apply_action(state, :remedy, %{order: order, actor: actor, event: event, at: at}),
    do: update(state, :remedy, Remedy.event(state.remedy, order, actor, event, at))

  def apply_action(state, :progress, %{
        actor: actor,
        authority: authority,
        entry: entry,
        referral: owner
      })
      when is_function(owner, 1) do
    update(state, :library, Library.record(state.library, actor, authority, entry, owner))
  end

  def apply_action(state, :progress, %{
        actor: actor,
        authority: authority,
        entry: entry,
        referral: referral
      })
      when referral in [:accepted, :rejected] do
    # A legacy fixture decision can represent ordinary progress only.
    # Mixed progress still requires a receipt from its existing Health owner.
    owner = fn
      {{:progress, _, _, _, _}, _, _, nil} -> {:ok, nil}
      _ -> {:error, :referral_failed}
    end

    update(state, :library, Library.record(state.library, actor, authority, entry, owner))
  end

  def apply_action(state, :restrict, %{restriction: restriction})
      when restriction in [:access, :deleted],
      do: {:ok, %{state | library: Library.restrict(state.library, restriction)}}

  def apply_action(_, _, _), do: {:error, :invalid_action}

  def history(state), do: state.continuity.history
  defdelegate settlement(qualification, commitment, receipts), to: Remedy

  defp advance(%{continuity: continuity} = state, {:ok, continuity}, _delivery), do: {:ok, state}

  defp advance(state, {:ok, continuity}, delivery),
    do: {:ok, %{state | continuity: continuity, library: %{state.library | delivery: delivery}}}

  defp advance(_, error, _), do: error

  defp update(state, key, {:ok, value}), do: {:ok, Map.put(state, key, value)}
  defp update(_, _, error), do: error
end
