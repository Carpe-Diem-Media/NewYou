defmodule NewYou.FP004Lab.IntakeBrowserDraft do
  @moduledoc """
  Unmounted synthetic single-answer form adapter. The opaque basis is a
  concurrency hint only. The owner checks authority and serializes the command,
  assertion and receipt under its subject lock on every request.
  """
  alias NewYou.FP004Lab
  alias NewYou.FP004Lab.{Authority, FormReceipt, Intake}

  def read(subject, credentials) do
    with_snapshot(subject, credentials, nil, fn history, {basis, _scope}, _ ->
      with {:ok, progress} <- FP004Lab.progress(subject, credentials, :standard) do
        {:ok, Map.merge(progress, %{form_basis: basis, current_event_id: resolved_id(history)})}
      end
    end)
  end

  defp resolved_id(history) do
    case Intake.resolve(history, :weight) do
      {:resolved, event} -> event.id
      _ -> nil
    end
  end

  def save(subject, credentials, operation, value, expected) do
    with_snapshot(subject, credentials, operation, fn history, {basis, scope}, reserved? ->
      receipt = FormReceipt.for_operation(subject, operation) |> Ash.read_one(authorize?: false)

      # A successful edit advances history. Replay checks the original form
      # against current authority without requiring the old history to be current.
      receipt_basis =
        :sha256
        |> :crypto.hash(:erlang.term_to_binary({scope, expected}))
        |> Base.url_encode64(padding: false)

      case command(receipt, reserved?, basis == expected, receipt_basis) do
        :accept -> accept(subject, credentials, operation, history, value, receipt_basis)
        {:replay, id, unchanged} -> replay(history, id, value, unchanged)
        error -> error
      end
    end)
  end

  defp command({:ok, nil}, true, _, _), do: {:error, :replay_mismatch}
  defp command({:ok, nil}, false, true, _), do: :accept
  defp command({:ok, nil}, false, _, _), do: {:error, :invalid_lineage}

  defp command({:ok, %{basis: basis, event_id: id, unchanged: noop}}, _, _, basis),
    do: {:replay, id, noop}

  defp command({:ok, _}, _, _, _), do: {:error, :replay_mismatch}
  defp command({:error, _} = error, _, _, _), do: error

  defp replay(history, id, value, unchanged) do
    case Enum.find(history, &(&1.id == id)) do
      %{value: ^value} = event -> {:ok, result(event, unchanged)}
      _ -> {:error, :replay_mismatch}
    end
  end

  defp accept(subject, credentials, operation, history, value, basis) do
    current = Intake.resolve(history, :weight)

    with {:ok, event, unchanged} <- apply_edit(subject, credentials, operation, current, value),
         {:ok, _} <-
           Ash.create(
             FormReceipt,
             %{
               subject_id: subject,
               operation_id: operation,
               event_id: event.id,
               basis: basis,
               unchanged: unchanged
             },
             action: :record,
             authorize?: false
           ) do
      {:ok, result(event, unchanged)}
    end
  end

  defp apply_edit(_, _, _, {:resolved, %{value: value} = event}, value), do: {:ok, event, true}
  defp apply_edit(_, _, _, {:unresolved, _}, _), do: {:error, :invalid_lineage}

  defp apply_edit(subject, credentials, operation, current, value) do
    {kind, parent} =
      case current do
        :missing -> {:observation, nil}
        {:resolved, event} -> {:correction, event.id}
      end

    with {:ok, event} <-
           FP004Lab.save_intake(subject, credentials, %{
             operation_id: operation,
             field: :weight,
             value: value,
             kind: kind,
             parent_id: parent,
             effective_at: ~U[2026-01-01 00:00:00Z]
           }) do
      {:ok, event, false}
    end
  end

  defp result(event, true), do: {:unchanged, event.id}
  defp result(event, false), do: event

  def receipt_state(%{id: id}, id), do: :saved
  def receipt_state({:unchanged, id}, id), do: :unchanged
  def receipt_state(_, _), do: :resumed

  defp with_snapshot(subject, credentials, operation, action) do
    transaction = fn ->
      case FP004Lab.form_snapshot(subject, credentials, operation) do
        {:ok, history, basis, reserved?} -> tag_refusal(action.(history, basis, reserved?))
        {:error, :denied} -> {:refused, :denied}
        error -> error
      end
    end

    case Ash.transact(Authority, transaction) do
      {:ok, {:refused, reason}} -> {:error, reason}
      {:ok, result} -> result
      _ -> {:error, :unavailable}
    end
  end

  # Business conflicts occur before a write. Other errors must roll back both
  # the assertion and its receipt, including a failure to record the receipt.
  defp tag_refusal({:error, reason})
       when reason in [:invalid_payload, :invalid_lineage, :replay_mismatch],
       do: {:refused, reason}

  defp tag_refusal(result), do: result
end
