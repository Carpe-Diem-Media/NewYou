defmodule NewYou.Audit.Pricing do
  @moduledoc """
  Admits a scoped pricing attempt before execution. Commerce and the receipt
  commit together. Recovery reads that receipt under the same lock as execution.
  """
  require Ash.Query
  alias NewYou.Audit.PricingAttempt

  @operations [:read, :draft, :allocation_approve, :approve, :withdraw]

  @doc "Admit and execute one authenticated decision, or replay its committed receipt."
  @spec run(map(), atom(), term(), term(), term(), map(), (-> term()), map()) ::
          {:ok, term()} | {:error, term()}
  def run(authority, operation, target_id, expected_id, request_id, changes, fun, session)
      when is_function(fun, 0) do
    with false <- Ash.DataLayer.in_transaction?(PricingAttempt),
         {:ok, ^authority} <- NewYou.Identity.Pricing.authorize(session, operation),
         {:ok, binding} <-
           binding(authority, operation, target_id, expected_id, request_id, changes),
         {:ok, attempt} <- admit(binding) do
      decide(attempt, binding, fun, session)
    else
      _ -> {:error, :evidence_admission_unavailable}
    end
  end

  defp decide(attempt, binding, fun, session) do
    # Preserve domain rejection atoms. Ash.transact wraps them as unknown errors.
    result =
      Ash.DataLayer.transaction(
        PricingAttempt,
        fn -> execute(attempt.id, binding, fun, session) end,
        nil,
        %{type: :custom, metadata: %{}},
        rollback_on_error?: true
      )

    with :ok <- recover(attempt.id) do
      case result do
        {:ok, {:ok, value}} -> {:ok, value}
        {:error, reason} -> {:error, reason}
      end
    end
  rescue
    _ -> {:error, :evidence_outcome_unavailable}
  end

  @doc "Reconcile open admissions after restart without repeating Commerce effects."
  @spec recover_pending() :: :ok | {:error, :evidence_outcome_unavailable}
  def recover_pending do
    case Ash.read(PricingAttempt, authorize?: false) do
      {:ok, attempts} -> Enum.reduce_while(attempts, :ok, &recover_next/2)
      _ -> {:error, :evidence_outcome_unavailable}
    end
  end

  defp recover_next(attempt, :ok) do
    case recover(attempt.id) do
      :ok -> {:cont, :ok}
      error -> {:halt, error}
    end
  end

  @doc "Serialize with the effect and record the outcome proven by the locked receipt."
  @spec recover(Ecto.UUID.t()) :: :ok | {:error, :evidence_outcome_unavailable}
  def recover(attempt_id) do
    with :ok <- outcome_checkpoint(),
         {:ok, :ok} <- Ash.transact(PricingAttempt, fn -> reconcile(attempt_id) end) do
      :ok
    else
      _ -> {:error, :evidence_outcome_unavailable}
    end
  end

  defp reconcile(id) do
    with {:ok, %PricingAttempt{} = attempt} <- locked_attempt(id),
         {:ok, existing} <- find_outcome(id) do
      if existing, do: :ok, else: insert_outcome(attempt)
    end
  end

  defp insert_outcome(attempt) do
    outcome = if attempt.completed, do: :succeeded, else: :failed

    with {:ok, _} <-
           Ash.create(NewYou.Audit.PricingOutcome, %{attempt_id: attempt.id, outcome: outcome},
             action: :record,
             authorize?: false
           ),
         do: :ok
  end

  defp locked_attempt(id) do
    PricingAttempt
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.lock(:for_update)
    |> Ash.read_one(authorize?: false)
  end

  defp find_outcome(id) do
    NewYou.Audit.PricingOutcome
    |> Ash.Query.filter(attempt_id == ^id)
    |> Ash.read_one(authorize?: false)
  end

  if Mix.env() == :test do
    defp outcome_checkpoint, do: Process.get({__MODULE__, :outcome_checkpoint}, :ok)
  else
    defp outcome_checkpoint, do: :ok
  end

  @doc "Record an attempted operation without credentials or raw input."
  @spec denied(atom(), term(), term()) :: :ok | {:error, :evidence_outcome_unavailable}
  def denied(operation, target_id, actor_id \\ nil) do
    if operation in @operations and (is_nil(target_id) or uuid?(target_id)) and
         (is_nil(actor_id) or uuid?(actor_id)) do
      case Ash.create(
             NewYou.Audit.PricingDenial,
             %{operation: operation, target_id: target_id, actor_id: actor_id},
             action: :record,
             authorize?: false
           ) do
        {:ok, _} -> :ok
        _ -> {:error, :evidence_outcome_unavailable}
      end
    else
      {:error, :evidence_outcome_unavailable}
    end
  rescue
    _ -> {:error, :evidence_outcome_unavailable}
  end

  defp binding(
         %{actor_id: actor, grant_id: grant, version: version} = authority,
         op,
         target,
         expected,
         request,
         changes
       ) do
    if map_size(authority) == 3 and op in @operations and
         Enum.all?([actor, grant, request], &uuid?/1) and
         Enum.all?([target, expected], &(is_nil(&1) or uuid?(&1))) and is_integer(version) and
         version > 0 and valid_changes?(op, changes) do
      {:ok,
       %{
         actor_id: actor,
         grant_id: grant,
         grant_version: version,
         operation: op,
         target_id: target,
         expected_id: expected,
         request_id: request,
         changes: changes
       }}
    else
      {:error, :invalid}
    end
  end

  defp binding(_, _, _, _, _, _), do: {:error, :invalid}

  defp valid_changes?(_, changes) when changes == %{}, do: true

  defp valid_changes?(:draft, %{terms_digest: digest} = changes) when map_size(changes) == 1,
    do: valid_digest?(digest)

  defp valid_changes?(_, _), do: false

  defp admit(binding) do
    case find(binding.request_id) do
      {:ok, nil} ->
        case admission_create(binding) do
          {:ok, attempt} -> {:ok, attempt}
          {:error, _} -> match_attempt(find(binding.request_id), binding)
        end

      result ->
        match_attempt(result, binding)
    end
  end

  if Mix.env() == :test do
    defp admission_create(binding) do
      if Process.get({__MODULE__, :admission_checkpoint}, :ok) == :ok,
        do: Ash.create(PricingAttempt, binding, action: :admit, authorize?: false),
        else: {:error, :injected_failure}
    end
  else
    defp admission_create(binding),
      do: Ash.create(PricingAttempt, binding, action: :admit, authorize?: false)
  end

  defp match_attempt({:ok, nil}, _), do: {:error, :evidence_admission_unavailable}

  defp match_attempt({:ok, attempt}, binding) do
    # JSON map keys are strings after persistence.
    expected = Map.update!(binding, :changes, &Map.new(&1, fn {k, v} -> {to_string(k), v} end))

    if Map.take(attempt, Map.keys(expected)) == expected,
      do: {:ok, attempt},
      else: {:error, :evidence_admission_unavailable}
  end

  defp match_attempt(_, _), do: {:error, :evidence_admission_unavailable}

  defp find(request_id) do
    PricingAttempt
    |> Ash.Query.filter(request_id == ^request_id)
    |> Ash.read_one(authorize?: false)
  end

  defp execute(id, binding, fun, session) do
    with {:ok, attempt} <- locked_attempt(id),
         {:ok, attempt} <- match_attempt({:ok, attempt}, binding),
         {:ok, outcome} <- find_outcome(id),
         true <- is_nil(outcome) or outcome.outcome == :succeeded,
         {:ok, authority} <- NewYou.Identity.Pricing.authorize(session, binding.operation, true),
         true <-
           authority == %{
             actor_id: binding.actor_id,
             grant_id: binding.grant_id,
             version: binding.grant_version
           } do
      apply_or_replay(attempt, binding.operation, fun)
    else
      false -> {:error, :attempt_failed}
      {:error, _} = error -> error
      _ -> {:error, :forbidden}
    end
  end

  defp apply_or_replay(%{completed: true} = attempt, operation, _) when operation != :read do
    Ash.get(NewYou.Commerce.OfferVersion, attempt.result_id, authorize?: false)
  end

  defp apply_or_replay(attempt, operation, fun) do
    with {:ok, result} <- fun.(),
         {:ok, _} <- complete(attempt, result, operation),
         do: {:ok, result}
  end

  defp complete(attempt, _result, :read) do
    Ash.update(attempt, %{result_id: nil}, action: :complete, authorize?: false)
  end

  defp complete(attempt, %{id: id}, _) when is_binary(id) do
    Ash.update(attempt, %{result_id: id}, action: :complete, authorize?: false)
  end

  defp complete(_, _, _), do: {:error, :evidence_outcome_unavailable}

  defp uuid?(value), do: match?({:ok, ^value}, Ecto.UUID.cast(value))

  defp valid_digest?(value) when is_binary(value),
    do: byte_size(value) == 64 and match?({:ok, _}, Base.decode16(value, case: :lower))

  defp valid_digest?(_), do: false
end
