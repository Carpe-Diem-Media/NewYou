defmodule NewYou.FP004Lab.IntakeBrowserDraft do
  @moduledoc """
  Unmounted synthetic single-answer form adapter. The opaque basis is a
  concurrency hint only. The owning fixture checks current authority and
  serializes reads and writes under its subject lock on every request.
  """
  alias NewYou.FP004Lab
  alias NewYou.FP004Lab.{Authority, Intake}

  def read(subject, credentials) do
    with_history(subject, credentials, fn history ->
      with {:ok, progress} <- FP004Lab.progress(subject, credentials, :standard) do
        {:ok, Map.put(progress, :form_basis, cursor(Intake.resolve(history, :weight)))}
      end
    end)
  end

  def save(subject, credentials, operation, value, expected) do
    with_history(subject, credentials, fn history ->
      current = Intake.resolve(history, :weight)
      prior = Enum.find(history, &(&1.operation_id == operation))

      case edit(prior, current, value, expected) do
        {:write, kind, parent} ->
          FP004Lab.save_intake(subject, credentials, %{
            operation_id: operation,
            field: :weight,
            value: value,
            kind: kind,
            parent_id: parent,
            effective_at: ~U[2026-01-01 00:00:00Z]
          })

        result ->
          result
      end
    end)
  end

  # Preserve business idempotency independently of the current rendered state.
  defp edit(%{field: :weight, parent_id: parent, kind: kind}, _, _, expected)
       when kind in [:observation, :correction] do
    if parent_cursor(parent) == expected,
      do: {:write, kind, parent},
      else: {:error, :replay_mismatch}
  end

  defp edit(nil, current, value, expected) do
    if cursor(current) == expected,
      do: next_edit(current, value),
      else: {:error, :invalid_lineage}
  end

  defp edit(_, _, _, _), do: {:error, :replay_mismatch}

  defp next_edit(:missing, _), do: {:write, :observation, nil}
  defp next_edit({:resolved, %{value: value, id: id}}, value), do: {:ok, {:unchanged, id}}
  defp next_edit({:resolved, %{id: parent}}, _), do: {:write, :correction, parent}
  defp next_edit(_, _), do: {:error, :invalid_lineage}

  defp cursor(:missing), do: parent_cursor(nil)
  defp cursor({:resolved, %{id: id}}), do: parent_cursor(id)
  defp cursor({:unresolved, _}), do: "unresolved"

  def receipt_state(%{id: id}, cursor), do: receipt_state(id, cursor, :saved)
  def receipt_state({:unchanged, id}, cursor), do: receipt_state(id, cursor, :unchanged)

  defp receipt_state(id, cursor, state),
    do: if(parent_cursor(id) == cursor, do: state, else: :resumed)

  defp parent_cursor(nil), do: "empty"
  defp parent_cursor(id), do: :sha256 |> :crypto.hash(id) |> Base.url_encode64(padding: false)

  defp with_history(subject, credentials, action) do
    transaction = fn ->
      with {:ok, history} <- FP004Lab.history(subject, credentials) do
        # Label expected business refusals without asking Ash to roll back
        # unrelated state. The nested owner action rolls back its own failure.
        {:form_result, action.(history)}
      end
    end

    case Ash.transact(Authority, transaction) do
      {:ok, {:form_result, result}} -> result
      _ -> {:error, :unavailable}
    end
  end
end
