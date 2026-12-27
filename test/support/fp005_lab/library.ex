defmodule FP005Lab.Library do
  @moduledoc """
  Synthetic, value-only library and progress experiment. Caller-supplied authority
  and owner responses are fixtures, not production authorization or persistence.
  """
  alias FP005Lab.ContentCompatibility

  defguardp token(value) when is_binary(value) and value != ""

  def new(
        %{
          subject: subject,
          right: right,
          plan: plan,
          pin: %{shared: shared, en: en, af: af},
          result: result
        } = delivery
      )
      when token(subject) and token(right) and token(plan) and token(shared) and
             token(en) and token(af) and is_list(result) and result != [] do
    {:ok, %{delivery: delivery, restriction: :none, entries: %{}, evidence: []}}
  end

  def new(_), do: {:error, :invalid_delivery}

  def read(state, actor, authority, snapshots, locale, unit)
      when locale in [:en, :af] and unit in [:kj, :kcal] and is_list(snapshots) do
    cond do
      not allowed?(state, actor, authority) ->
        {:error, :denied}

      ContentCompatibility.current_use(state.delivery.pin, snapshots) != :eligible ->
        {:error, :ineligible}

      true ->
        {:ok, %{delivery: state.delivery, locale: locale, unit: unit}}
    end
  end

  def read(_, _, _, _, _, _), do: {:error, :denied}

  def progress(state, actor, authority) do
    if allowed?(state, actor, authority) do
      {:ok, state.entries |> Map.values() |> Enum.sort_by(& &1.id)}
    else
      {:error, :denied}
    end
  end

  def record(state, actor, authority, %{id: id, period: period, value: value} = entry, owner)
      when is_binary(id) and id != "" and period in [:daily, :weekly] and is_binary(value) and
             value != "" and is_function(owner, 1) do
    cond do
      not allowed?(state, actor, authority) -> {:error, :denied}
      not valid_entry?(entry) -> {:error, :invalid_entry}
      true -> reconcile(state, entry, owner)
    end
  end

  def record(_, _, _, _, _), do: {:error, :invalid_entry}

  def restrict(state, :deleted), do: %{state | restriction: :deleted, entries: %{}}
  def restrict(%{restriction: :deleted} = state, :access), do: state
  def restrict(state, :access), do: %{state | restriction: :access}

  defp allowed?(%{restriction: :none, delivery: %{subject: subject, right: right}}, subject, %{
         right: right,
         access: true,
         purpose: true
       }),
       do: true

  defp allowed?(_, _, _), do: false

  defp valid_entry?(entry) do
    (Map.keys(entry) |> Enum.sort()) in [
      [:id, :period, :value],
      [:health_fact, :id, :period, :value]
    ] and
      (not Map.has_key?(entry, :health_fact) or
         (is_binary(entry.health_fact) and entry.health_fact != ""))
  end

  defp reconcile(state, %{health_fact: fact} = entry, owner) do
    progress = Map.delete(entry, :health_fact)

    case Map.get(state.entries, entry.id) do
      nil ->
        refer(state, progress, fact, owner, nil)

      %{health_receipt: receipt} = saved ->
        if Map.delete(saved, :health_receipt) == progress,
          do: refer(state, progress, fact, owner, receipt),
          else: {:error, :conflict}

      _ ->
        {:error, :conflict}
    end
  end

  defp reconcile(state, entry, owner) do
    case Map.fetch(state.entries, entry.id) do
      {:ok, ^entry} -> {:ok, state}
      {:ok, _} -> {:error, :conflict}
      :error -> refer(state, entry, nil, owner, nil)
    end
  end

  # Only Health can compare the Health part of a retry. Progress never keeps the
  # value or a derivative of it, and cannot treat a failed recheck as success.
  defp refer(%{delivery: delivery} = state, entry, fact, owner, previous) do
    operation = {:progress, delivery.subject, delivery.right, delivery.plan, entry.id}

    case owner.({operation, entry.period, entry.value, fact}) do
      {:ok, nil} when is_nil(fact) -> put_entry(state, entry, false)
      {:ok, receipt} when is_binary(fact) -> accept_receipt(state, entry, receipt, previous)
      {:error, :conflict} -> {:error, :conflict}
      _ -> {:error, :referral_failed}
    end
  end

  defp accept_receipt(state, entry, receipt, previous) do
    case Ecto.UUID.cast(receipt) do
      {:ok, ^receipt} when is_nil(previous) ->
        put_entry(state, Map.put(entry, :health_receipt, receipt), true)

      {:ok, ^receipt} when previous == receipt ->
        {:ok, state}

      {:ok, ^receipt} ->
        {:error, :conflict}

      _ ->
        {:error, :referral_failed}
    end
  end

  defp put_entry(state, entry, referred?) do
    evidence =
      [{:progress_recorded, entry.id}] ++
        if(referred?, do: [{:health_observation_accepted, entry.id}], else: [])

    {:ok,
     %{
       state
       | entries: Map.put(state.entries, entry.id, entry),
         evidence: state.evidence ++ evidence
     }}
  end
end
