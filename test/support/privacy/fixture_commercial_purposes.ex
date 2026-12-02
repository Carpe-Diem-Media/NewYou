defmodule NewYou.Privacy.FixtureCommercialPurposes do
  @moduledoc false

  alias NewYou.Privacy.FixtureCommercialPurpose
  alias NewYou.Repo

  require Ash.Query

  @unavailable {:error, :privacy_authority_unavailable}

  def allow(subject_id, case_id) do
    Repo.without_query_telemetry(fn ->
      case Ash.create(FixtureCommercialPurpose, %{subject_id: subject_id, case_id: case_id},
             action: :allow,
             authorize?: false
           ) do
        {:ok, _} -> :ok
        _ -> @unavailable
      end
    end)
  end

  def withdraw(subject_id, case_id) do
    result =
      Repo.without_query_telemetry(fn ->
        Ash.transact(FixtureCommercialPurpose, fn -> withdraw_locked(subject_id, case_id) end)
      end)

    case result do
      {:ok, :ok} -> :ok
      _ -> @unavailable
    end
  end

  defp withdraw_locked(subject_id, case_id) do
    with {:ok, %FixtureCommercialPurpose{} = purpose} <- lock(subject_id, case_id),
         {:ok, _} <- Ash.update(purpose, %{}, action: :withdraw, authorize?: false),
         do: :ok
  end

  def require_current_locked(subject_id, case_id) do
    with true <- Ash.DataLayer.in_transaction?(FixtureCommercialPurpose),
         {:ok, %FixtureCommercialPurpose{withdrawn?: false}} <- lock(subject_id, case_id) do
      :ok
    else
      _ -> @unavailable
    end
  end

  defp lock(subject_id, case_id) do
    FixtureCommercialPurpose
    |> Ash.Query.filter(subject_id == ^subject_id and case_id == ^case_id)
    |> Ash.Query.lock(:for_update)
    |> Ash.read_one(authorize?: false)
  end
end
