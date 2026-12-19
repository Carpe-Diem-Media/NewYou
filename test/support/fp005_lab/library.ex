defmodule FP005Lab.Library do
  @moduledoc """
  Synthetic, value-only library and progress experiment. Caller-supplied authority
  and owner responses are fixtures, not production authorization or persistence.
  """
  alias FP005Lab.ContentCompatibility

  def new(
        %{
          subject: subject,
          right: right,
          plan: plan,
          pin: %{shared: shared, en: en, af: af},
          result: result
        } = delivery
      )
      when is_binary(subject) and subject != "" and is_binary(right) and right != "" and
             is_binary(plan) and plan != "" and is_binary(shared) and shared != "" and
             is_binary(en) and en != "" and is_binary(af) and af != "" and is_list(result) and
             result != [] do
    {:ok,
     %{delivery: delivery, restriction: :none, entries: %{}, fingerprints: %{}, evidence: []}}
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
      Map.get(state.fingerprints, id) == fingerprint(entry) -> {:ok, state}
      Map.has_key?(state.entries, id) -> {:error, :conflict}
      not valid_entry?(entry) -> {:error, :invalid_entry}
      true -> save(state, entry, owner)
    end
  end

  def record(_, _, _, _, _), do: {:error, :invalid_entry}

  def restrict(state, :deleted),
    do: %{state | restriction: :deleted, entries: %{}, fingerprints: %{}, evidence: []}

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

  defp save(state, entry, owner) do
    case Map.fetch(entry, :health_fact) do
      :error ->
        put_entry(state, entry, false)

      {:ok, fact} ->
        case owner.(fact) do
          :accepted -> put_entry(state, entry, true)
          _ -> {:error, :referral_failed}
        end
    end
  end

  defp fingerprint(entry),
    do: :crypto.hash(:sha256, :erlang.term_to_binary(entry, [:deterministic]))

  defp put_entry(state, entry, referred?) do
    evidence =
      [{:progress_recorded, entry.id}] ++
        if(referred?, do: [{:safety_referred, entry.id}], else: [])

    {:ok,
     %{
       state
       | entries: Map.put(state.entries, entry.id, Map.delete(entry, :health_fact)),
         fingerprints: Map.put(state.fingerprints, entry.id, fingerprint(entry)),
         evidence: state.evidence ++ evidence
     }}
  end
end
