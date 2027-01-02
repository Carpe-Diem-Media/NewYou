defmodule NewYou.Privacy.SyntheticSuppression do
  @moduledoc """
  Privacy owns the persisted TEST-only deletion fixture. A signed completed
  deletion is terminal. The row holds an opaque subject ID, suppression status
  and a separate declaration permission that defaults to unset.
  """
  alias NewYou.{Identity, Repo}
  alias NewYou.Privacy.SyntheticDeletionScope
  alias NewYou.Proof.PlanPaymentObservation
  require Ash.Query

  @doc "Register an eligible synthetic subject. A replay cannot reset suppression."
  @spec register(map()) :: :ok | {:error, :suppression_unavailable}
  def register(credentials) do
    result =
      Ash.transact(SyntheticDeletionScope, fn ->
        with {:ok, %{account_id: id}} <- Identity.authorize_canonical_session(credentials),
             {:ok, record} <- locked_scope(id),
             {:ok, _} <- ensure_registered(record, id) do
          :ok
        end
      end)

    case result do
      {:ok, :ok} -> :ok
      _ -> {:error, :suppression_unavailable}
    end
  end

  @doc "Allow only the signed TEST declaration purpose. Withdrawal and deletion are terminal."
  @spec allow_declarations(PlanPaymentObservation.t()) :: :ok | {:error, :suppression_unavailable}
  def allow_declarations(observation), do: change_purpose(observation, :allow_declarations)

  @doc "Withdraw the TEST purpose and erase the subject's declarations in the same commit."
  @spec withdraw_declarations(PlanPaymentObservation.t()) ::
          :ok | {:error, :suppression_unavailable}
  def withdraw_declarations(observation), do: change_purpose(observation, :withdraw_declarations)

  @doc "Record scoped synthetic Assessment permission under the subject lock."
  @spec allow_attempts(PlanPaymentObservation.t()) :: :ok | {:error, :suppression_unavailable}
  def allow_attempts(observation), do: change_purpose(observation, :allow_attempts)

  @doc "Withdraw synthetic Assessment permission and erase its private work."
  @spec withdraw_attempts(PlanPaymentObservation.t()) :: :ok | {:error, :suppression_unavailable}
  def withdraw_attempts(observation), do: change_purpose(observation, :withdraw_attempts)

  @doc "Allow the separate signed synthetic Health storage purpose."
  @spec allow_health_storage(PlanPaymentObservation.t()) ::
          :ok | {:error, :suppression_unavailable}
  def allow_health_storage(observation), do: change_purpose(observation, :allow_health_storage)

  @doc "Withdraw only the TEST Health storage purpose and atomically erase its assertions."
  @spec withdraw_health_storage(PlanPaymentObservation.t()) ::
          :ok | {:error, :suppression_unavailable}
  def withdraw_health_storage(observation),
    do: change_purpose(observation, :withdraw_health_storage)

  @doc "Allow only the separate signed synthetic Safety evidence-preparation purpose."
  @spec allow_safety_preparation(PlanPaymentObservation.t()) ::
          :ok | {:error, :suppression_unavailable}
  def allow_safety_preparation(observation),
    do: change_purpose(observation, :allow_safety_preparation)

  @doc "Withdraw the synthetic Safety purpose and erase its receipts, not Health facts."
  @spec withdraw_safety_preparation(PlanPaymentObservation.t()) ::
          :ok | {:error, :suppression_unavailable}
  def withdraw_safety_preparation(observation),
    do: change_purpose(observation, :withdraw_safety_preparation)

  defp change_purpose(observation, action) do
    with {:ok, %{scope: ^action, subject_id: id}} <- PlanPaymentObservation.verify(observation),
         {:ok, :ok} <- transact(fn -> change_purpose_locked(id, action) end) do
      :ok
    else
      _ -> {:error, :suppression_unavailable}
    end
  end

  defp transact(callback) do
    Repo.without_query_telemetry(fn -> Ash.transact(SyntheticDeletionScope, callback) end)
  end

  defp change_purpose_locked(id, action) do
    case locked_scope(id) do
      {:ok, %{suppressed?: false} = scope} -> apply_purpose(scope, action)
      _ -> {:error, :suppression_unavailable}
    end
  end

  defp apply_purpose(%{declaration_purpose: :allowed}, :allow_declarations), do: :ok

  defp apply_purpose(%{declaration_purpose: :withdrawn}, :allow_declarations),
    do: {:error, :suppression_unavailable}

  defp apply_purpose(%{attempt_purpose: :allowed}, :allow_attempts), do: :ok

  defp apply_purpose(%{health_storage_purpose: :allowed}, :allow_health_storage), do: :ok

  defp apply_purpose(%{health_storage_purpose: :withdrawn}, :allow_health_storage),
    do: {:error, :suppression_unavailable}

  defp apply_purpose(scope, :allow_health_storage) do
    with {:ok, _} <- Ash.update(scope, %{}, action: :allow_health_storage, authorize?: false),
         do: :ok
  end

  defp apply_purpose(scope, :withdraw_health_storage) do
    with {:ok, _} <- Ash.update(scope, %{}, action: :withdraw_health_storage, authorize?: false),
         :ok <- NewYou.Safety.erase_bases_locked(scope.subject_id),
         do: NewYou.Health.erase_assertions_locked(scope.subject_id)
  end

  defp apply_purpose(%{health_storage_purpose: :withdrawn}, :allow_safety_preparation),
    do: {:error, :suppression_unavailable}

  defp apply_purpose(%{safety_preparation_purpose: :allowed}, :allow_safety_preparation), do: :ok

  defp apply_purpose(%{safety_preparation_purpose: :withdrawn}, :allow_safety_preparation),
    do: {:error, :suppression_unavailable}

  defp apply_purpose(scope, :allow_safety_preparation) do
    with {:ok, _} <- Ash.update(scope, %{}, action: :allow_safety_preparation, authorize?: false),
         do: :ok
  end

  defp apply_purpose(scope, :withdraw_safety_preparation) do
    with {:ok, _} <-
           Ash.update(scope, %{}, action: :withdraw_safety_preparation, authorize?: false),
         do: NewYou.Safety.erase_bases_locked(scope.subject_id)
  end

  defp apply_purpose(scope, :withdraw_attempts) do
    with {:ok, _} <- Ash.update(scope, %{}, action: :withdraw_attempts, authorize?: false),
         do: NewYou.Temperament.erase_attempts_locked(scope.subject_id)
  end

  defp apply_purpose(scope, action) do
    with {:ok, updated} <- Ash.update(scope, %{}, action: action, authorize?: false) do
      if updated.declaration_purpose == :withdrawn,
        do: NewYou.Temperament.erase_declarations_locked(scope.subject_id),
        else: :ok
    end
  end

  @doc "Read current attempt authority under the deletion lock through the caller's commit."
  @spec attempt_status_locked(Ecto.UUID.t()) :: :allowed | :erase | :unavailable
  def attempt_status_locked(id) do
    with true <- Ash.DataLayer.in_transaction?(SyntheticDeletionScope),
         {:ok, scope} <- locked_scope(id) do
      case scope do
        %{suppressed?: true} -> :erase
        %{attempt_purpose: :withdrawn} -> :erase
        %{attempt_purpose: :allowed} -> :allowed
        _ -> :unavailable
      end
    else
      _ -> :unavailable
    end
  end

  @doc "Read current fictional Health storage authority under the caller's terminal deletion lock."
  @spec health_storage_status_locked(Ecto.UUID.t()) :: :allowed | :erase | :unavailable
  def health_storage_status_locked(id) do
    with true <- Ash.DataLayer.in_transaction?(SyntheticDeletionScope),
         {:ok, scope} <- locked_scope(id) do
      case scope do
        %{suppressed?: true} -> :erase
        %{health_storage_purpose: :withdrawn} -> :erase
        %{health_storage_purpose: :allowed} -> :allowed
        _ -> :unavailable
      end
    else
      _ -> :unavailable
    end
  end

  @doc "Read current distinct TEST Safety preparation scope under the same Privacy row lock."
  @spec safety_preparation_status_locked(Ecto.UUID.t()) :: :allowed | :erase | :unavailable
  def safety_preparation_status_locked(id) do
    with true <- Ash.DataLayer.in_transaction?(SyntheticDeletionScope),
         {:ok, scope} <- locked_scope(id) do
      case scope do
        %{suppressed?: true} -> :erase
        %{health_storage_purpose: :withdrawn} -> :erase
        %{safety_preparation_purpose: :withdrawn} -> :erase
        %{health_storage_purpose: :allowed, safety_preparation_purpose: :allowed} -> :allowed
        _ -> :unavailable
      end
    else
      _ -> :unavailable
    end
  end

  @doc "Read current declaration authority under the deletion lock through the caller's commit."
  @spec declaration_status_locked(Ecto.UUID.t()) :: :allowed | :erase | :unavailable
  def declaration_status_locked(id) do
    with true <- Ash.DataLayer.in_transaction?(SyntheticDeletionScope),
         {:ok, scope} <- locked_scope(id) do
      case scope do
        %{suppressed?: true} -> :erase
        %{declaration_purpose: :withdrawn} -> :erase
        %{declaration_purpose: :allowed} -> :allowed
        _ -> :unavailable
      end
    else
      _ -> :unavailable
    end
  end

  @doc "Persist qualified synthetic completion and preserve it on every retry."
  @spec suppress(PlanPaymentObservation.t()) :: :ok | {:error, :suppression_unavailable}
  def suppress(observation) do
    with {:ok, %{scope: :completed_deletion, subject_id: id}} <-
           PlanPaymentObservation.verify(observation),
         {:ok, %SyntheticDeletionScope{suppressed?: true}} <-
           transact(fn -> suppress_locked(id) end) do
      :ok
    else
      _ -> {:error, :suppression_unavailable}
    end
  end

  @doc "Read current authority in the caller's transaction and retain the row lock until commit."
  @spec locked_status(String.t()) :: {:ok, :allowed | :suppressed | :missing} | {:error, term()}
  def locked_status(subject_id) do
    case locked_scope(subject_id) do
      {:ok, nil} -> {:ok, :missing}
      {:ok, %{suppressed?: true}} -> {:ok, :suppressed}
      {:ok, %{suppressed?: false}} -> {:ok, :allowed}
      {:error, _} = error -> error
    end
  end

  @doc "Read the current synthetic status for a projection without acquiring a write lock."
  def current_status(subject_id) do
    case SyntheticDeletionScope
         |> Ash.Query.filter(subject_id == ^subject_id)
         |> Ash.read_one(authorize?: false) do
      {:ok, nil} -> {:ok, :missing}
      {:ok, %{suppressed?: true}} -> {:ok, :suppressed}
      {:ok, %{suppressed?: false}} -> {:ok, :allowed}
      {:error, _} = error -> error
    end
  end

  defp suppress_locked(id) do
    with {:ok, %SyntheticDeletionScope{} = record} <- locked_scope(id),
         {:ok, suppressed} <- Ash.update(record, %{}, action: :suppress, authorize?: false),
         :ok <- NewYou.Temperament.erase_attempts_locked(id),
         :ok <- NewYou.Temperament.erase_declarations_locked(id),
         :ok <- NewYou.Safety.erase_bases_locked(id),
         :ok <- NewYou.Health.erase_assertions_locked(id) do
      suppressed
    else
      _ -> {:error, :suppression_unavailable}
    end
  end

  defp locked_scope(subject_id) do
    SyntheticDeletionScope
    |> Ash.Query.filter(subject_id == ^subject_id)
    |> Ash.Query.lock(:for_update)
    |> Ash.read_one(authorize?: false)
  end

  defp ensure_registered(nil, id),
    do:
      Ash.create(SyntheticDeletionScope, %{subject_id: id}, action: :register, authorize?: false)

  defp ensure_registered(record, _id), do: {:ok, record}
end
