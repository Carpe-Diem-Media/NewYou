defmodule NewYou.FP004Lab.ExportAudit do
  @moduledoc """
  TEST-only evidence of internal synthetic sink counts. Transport acceptance,
  confirmed delivery and recipient receipt are separate, unobserved events.
  """
  alias NewYou.FP004Lab.{Authority, ExportAdmission, ExportObservation, ExportRequest}
  require Ash.Query

  def binding(request, owner, purpose, projection_digest) do
    context =
      {:export_v1, request.id, request.authority_id, request.generation, owner,
       request.subject_id, purpose, projection_digest}

    :crypto.hash(:sha256, :erlang.term_to_binary(context, [:deterministic]))
  end

  def observation(id), do: read(id, :initial)

  defp read(id, kind) do
    ExportObservation
    |> Ash.Query.filter(admission_id == ^id and kind == ^kind)
    |> Ash.read_one(authorize?: false)
  end

  # A replay can compare a label, never supply the first observation.
  def record(id, outcome) do
    case observation(id) do
      {:ok, %{outcome: ^outcome} = saved} -> {:ok, saved}
      _ -> {:error, :mismatch}
    end
  end

  # Pending commits independently under the observer's authority lock. Only
  # after that lock is gone can recovery take ownership of an unfinished sink.
  def recover_unknown(id) do
    # A nested caller could reacquire its own observer lock.
    if NewYou.Repo.in_transaction?(),
      do: {:error, :mismatch},
      else: transaction(fn -> recover(id) end)
  end

  defp recover(id) do
    with {:ok, %ExportAdmission{request_id: request_id}} <-
           Ash.get(ExportAdmission, id, authorize?: false),
         {:ok, %ExportRequest{authority_id: authority_id, expires_at: expires_at}} <-
           Ash.get(ExportRequest, request_id, authorize?: false),
         {:ok, %Authority{}} <-
           Authority
           |> Ash.Query.filter(id == ^authority_id)
           |> Ash.Query.lock("FOR UPDATE SKIP LOCKED")
           |> Ash.read_one(authorize?: false),
         {:ok, attempt} <- locked(id) do
      recover_phase(attempt, expires_at)
    else
      _ -> {:error, :mismatch}
    end
  end

  # Before pending there may be a live owner between transactions. The
  # request deadline ends its right to progress. No sink runs before pending.
  defp recover_phase(%{phase: phase} = attempt, expires_at)
       when phase in [:admitted, :released] do
    if DateTime.compare(expires_at, DateTime.utc_now()) == :gt do
      {:error, :mismatch}
    else
      outcome =
        if phase == :admitted, do: :interrupted_before_release, else: :interrupted_before_handoff

      append(attempt, :initial, outcome, outcome)
    end
  end

  defp recover_phase(%{phase: :pending} = attempt, _),
    do: append(attempt, :initial, :unknown, :unknown)

  defp recover_phase(%{phase: phase, id: id}, _) when phase in [:unknown, :reconciled],
    do: record(id, :unknown)

  defp recover_phase(%{phase: phase, id: id}, _)
       when phase in [:interrupted_before_release, :interrupted_before_handoff, :marker_failed],
       do: record(id, phase)

  defp recover_phase(_, _), do: {:error, :mismatch}

  def reconcile(id, proof) when is_binary(proof) do
    with {:ok, {^id, binding, receipt, count, size}} <-
           Phoenix.Token.verify(NewYouWeb.Endpoint, "fp004-sink", proof, max_age: :infinity),
         {:ok, ^receipt} <- Ecto.UUID.cast(receipt),
         observed when observed in [:none, :partial, :complete] <- outcome(count, size) do
      transaction(fn -> reconcile_locked(id, binding, receipt, observed) end)
    else
      _ -> {:error, :mismatch}
    end
  end

  def reconcile(_, _), do: {:error, :mismatch}

  defp reconcile_locked(id, binding, receipt, outcome) do
    with {:ok, %ExportAdmission{binding: ^binding} = attempt} <- locked(id),
         {:ok, %{outcome: :unknown}} <- observation(id) do
      resolve(attempt, receipt, outcome)
    else
      _ -> {:error, :mismatch}
    end
  end

  def outcome(0, size) when is_integer(size) and size >= 0, do: :none
  def outcome(size, size) when is_integer(size) and size > 0, do: :complete

  def outcome(count, size)
      when is_integer(count) and is_integer(size) and count > 0 and count < size,
      do: :partial

  def outcome(_, _), do: {:error, :mismatch}

  defp resolve(%{phase: :unknown} = attempt, receipt, outcome),
    do: append(attempt, :resolution, outcome, :reconciled, receipt)

  defp resolve(%{phase: :reconciled, id: id}, receipt, outcome) do
    case read(id, :resolution) do
      {:ok, %{sink_receipt_id: ^receipt, outcome: ^outcome} = saved} -> {:ok, saved}
      _ -> {:error, :mismatch}
    end
  end

  defp append(attempt, kind, outcome, phase, receipt \\ nil) do
    with {:ok, record} <-
           Ash.create(
             ExportObservation,
             %{admission_id: attempt.id, kind: kind, outcome: outcome, sink_receipt_id: receipt},
             action: :record,
             authorize?: false
           ),
         {:ok, _} <- Ash.update(attempt, %{phase: phase}, action: :advance, authorize?: false) do
      {:ok, record}
    end
  end

  defp locked(id) do
    ExportAdmission
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.lock(:for_update)
    |> Ash.read_one(authorize?: false)
  end

  defp transaction(fun) do
    case Ash.transact(ExportAdmission, fun) do
      {:ok, result} -> result
      {:error, _} -> {:error, :mismatch}
    end
  end
end
