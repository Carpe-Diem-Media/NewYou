defmodule NewYou.FP004Lab.Protocol.Audit do
  @moduledoc false
  alias NewYou.FP004Lab.Protocol.{Evidence, Obligation, Version}
  require Ash.Query

  def obligation(scope, version) do
    Obligation
    |> Ash.Query.filter(scope == ^scope and version == ^version)
    |> Ash.read_one(authorize?: false)
  end

  def reconcile(scope, version) do
    case Ash.transact(Obligation, fn -> reconcile_locked(scope, version) end) do
      {:ok, result} -> result
      {:error, _} -> {:error, :mismatch}
    end
  end

  defp reconcile_locked(scope, version) do
    with {:ok, %Obligation{event: :withdrawn} = obligation} <-
           Obligation
           |> Ash.Query.filter(scope == ^scope and version == ^version)
           |> Ash.Query.lock(:for_update)
           |> Ash.read_one(authorize?: false),
         {:ok, %Version{}} <-
           Version
           |> Ash.Query.filter(
             scope == ^scope and version == ^version and withdrawal_id == ^obligation.id
           )
           |> Ash.read_one(authorize?: false),
         {:ok, existing} <-
           Evidence
           |> Ash.Query.filter(obligation_id == ^obligation.id)
           |> Ash.read_one(authorize?: false) do
      materialize(obligation, existing)
    else
      _ -> {:error, :mismatch}
    end
  end

  defp materialize(%Obligation{state: :fulfilled}, %Evidence{event: :withdrawn} = evidence),
    do: {:ok, evidence}

  defp materialize(%Obligation{state: :pending} = obligation, nil) do
    with {:ok, evidence} <-
           Ash.create(Evidence, %{obligation_id: obligation.id, event: :withdrawn},
             action: :materialize,
             authorize?: false
           ),
         {:ok, _} <-
           Ash.update(obligation, %{state: :fulfilled}, action: :fulfil, authorize?: false) do
      {:ok, evidence}
    end
  end

  defp materialize(_, _), do: {:error, :mismatch}
end
