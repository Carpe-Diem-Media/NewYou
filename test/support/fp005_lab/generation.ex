defmodule FP005Lab.Generation do
  @moduledoc """
  Attempt history inside the locked disposable workspace. Two failures are a
  fixture budget only. Interrupted work is reconciled under the same row lock
  as delivery, so a late result cannot compete with the next attempt.
  """
  @budget 2

  def new, do: %{attempts: [], alerts: [], failures: 0}

  def start(%{status: :ready, entitlement: :held} = s, id) when is_binary(id) do
    log = s.generation

    if match?({:ok, ^id}, Ecto.UUID.cast(id)) and not Enum.any?(log.attempts, &(&1.id == id)) do
      attempt = %{id: id, request: s.request, outcome: :running}
      fact = %{id: id, request: s.request, kind: :attempt, day: Date.utc_today()}
      log = %{log | attempts: [attempt | log.attempts]}
      {:ok, %{s | generation: log, status: :generating, facts: [fact | s.facts]}}
    else
      {:error, :denied}
    end
  end

  def start(_, _), do: {:error, :denied}

  def current?(
        %{
          status: :generating,
          request: request,
          generation: %{
            attempts: [
              %{request: request, id: id, outcome: :running} | _
            ]
          }
        },
        id
      ),
      do: true

  def current?(_, _), do: false

  def finish(s, outcome) do
    [attempt | rest] = s.generation.attempts
    updated = put_in(s.generation.attempts, [%{attempt | outcome: outcome} | rest])
    result(updated, outcome)
  end

  def resume(%{status: :delayed, request: request} = s, request) do
    {:ok, %{s | status: :ready, generation: %{s.generation | failures: 0}}}
  end

  def resume(_, _), do: {:error, :denied}

  defp result(s, outcome) when outcome in [:delivered, :unfulfillable, :cancelled],
    do: %{s | status: outcome}

  defp result(s, :invariant), do: alert(s, :invariant, :generation_error)

  defp result(s, outcome) when outcome in [:interrupted, :unavailable] do
    s = update_in(s.generation.failures, &(&1 + 1))

    if s.generation.failures >= @budget,
      do: alert(s, :retry_exhausted, :delayed),
      else: %{s | status: :ready}
  end

  defp alert(s, reason, status) do
    alert = %{reason: reason, request: s.request}
    log = s.generation
    %{s | status: status, generation: %{log | alerts: Enum.uniq([alert | log.alerts])}}
  end
end
