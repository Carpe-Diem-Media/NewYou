defmodule NewYou.FP004Lab.ProgressReferral do
  @moduledoc """
  Disposable TEST adapter from a single mixed progress operation to the Health
  owner. Only the opaque event ID crosses back. The original occurrence time is
  supplied by the fixture and must be retained on retries, not read from a clock.

  The existing owner enforces authorization, exact replay and disposition in
  PostgreSQL. Its generic rejection is not evidence that any fact was accepted.
  """

  alias FP005Lab.ProgressIntent
  alias NewYou.FP004Lab

  def accept(
        {{:progress, subject, right, plan, entry_id} = operation, period, value, fact},
        %{right: right} = credentials,
        %DateTime{} = effective_at
      )
      when is_binary(subject) and is_binary(right) and is_binary(plan) and is_binary(entry_id) do
    input = %{
      operation_id: operation_id(operation),
      kind: :observation,
      effective_at: effective_at,
      value: fact
    }

    # Health locks the subject until this outer transaction finishes. A retry
    # sees both the accepted observation and its original Progress intent.
    save = fn ->
      with {:ok, %{id: receipt}} <- FP004Lab.write(subject, credentials, input) do
        ProgressIntent.reconcile(receipt, period, value)
      end
    end

    case Ash.transact(ProgressIntent, save) do
      {:ok, {:ok, receipt}} -> {:ok, receipt}
      {:ok, :conflict} -> {:error, :conflict}
      _ -> {:error, :referral_failed}
    end
  end

  def accept(_, _, _), do: {:error, :referral_failed}

  # An application-defined UUIDv8 names the operation, not the data: retries use
  # the same ID across processes; changing the fact must *not* change the ID.
  # The domain tag and length-framed binary tuple prevent joining unrelated IDs.
  defp operation_id(operation) do
    key = :erlang.term_to_binary({:fp005_progress_referral_v1, operation})
    <<a::48, _::4, b::12, _::2, c::62, _::binary>> = :crypto.hash(:sha256, key)
    Ecto.UUID.load!(<<a::48, 8::4, b::12, 2::2, c::62>>)
  end
end
