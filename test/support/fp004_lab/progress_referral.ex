defmodule NewYou.FP004Lab.ProgressReferral do
  @moduledoc """
  Both check-in types reserve the same scoped Progress operation before any
  Health write. A failed observation rolls back the reservation. Only Health
  compares clinical values on retries, using the original occurrence time.
  """

  alias FP005Lab.ProgressIntent
  alias NewYou.FP004Lab

  def accept(
        {{:progress, subject, right, plan, entry_id} = operation, period, value, fact},
        %{right: right} = credentials,
        %DateTime{} = effective_at
      )
      when is_binary(subject) and is_binary(right) and is_binary(plan) and is_binary(entry_id) do
    id = operation_id(operation)
    kind = if is_nil(fact), do: :ordinary, else: :mixed

    save = fn ->
      with :ok <- ProgressIntent.reconcile(id, kind, period, value) do
        observe(subject, credentials, id, effective_at, fact)
      end
    end

    case Ash.transact(ProgressIntent, save) do
      {:ok, {:ok, receipt}} -> {:ok, receipt}
      {:ok, :conflict} -> {:error, :conflict}
      _ -> {:error, :referral_failed}
    end
  end

  def accept(_, _, _), do: {:error, :referral_failed}

  defp observe(_, _, _, _, nil), do: {:ok, nil}

  defp observe(subject, credentials, id, effective_at, fact) do
    input = %{operation_id: id, kind: :observation, effective_at: effective_at, value: fact}

    with {:ok, %{id: receipt}} <- FP004Lab.write(subject, credentials, input) do
      {:ok, receipt}
    end
  end

  # An application-defined UUIDv8 names the operation, not the data: retries use
  # the same ID across processes; changing the fact must *not* change the ID.
  # The domain tag and length-framed binary tuple prevent joining unrelated IDs.
  defp operation_id(operation) do
    key = :erlang.term_to_binary({:fp005_progress_referral_v1, operation})
    <<a::48, _::4, b::12, _::2, c::62, _::binary>> = :crypto.hash(:sha256, key)
    Ecto.UUID.load!(<<a::48, 8::4, b::12, 2::2, c::62>>)
  end
end
