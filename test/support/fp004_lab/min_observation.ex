defmodule NewYou.FP004Lab.MinObservation do
  @moduledoc """
  Local synthetic witness only. No Analytics record, metric, cohort or publication.

  The closure keeps the lab receipt private and ephemeral. Each check takes the
  existing Health/Privacy authority lock before the current protocol lock, as
  the inherited protocol probe does. Neither source values nor protocol
  outcomes cross this seam.
  """
  alias NewYou.FP004Lab
  alias NewYou.FP004Lab.Protocol

  @unavailable {:error, :unavailable}

  def capture(subject, credentials, binding) do
    with {:ok, baseline} <- current_basis(subject, credentials, binding) do
      {:ok,
       fn
         ^subject, current_credentials -> verify(subject, current_credentials, binding, baseline)
         _, _ -> @unavailable
       end}
    end
  end

  defp verify(subject, credentials, binding, baseline) do
    case current_basis(subject, credentials, binding) do
      {:ok, ^baseline} -> :current_fixture
      _ -> @unavailable
    end
  end

  defp current_basis(subject, credentials, {_, _, _, _} = binding) do
    case Ash.transact(Protocol.Scope, fn -> locked_basis(subject, credentials, binding) end) do
      {:ok, {:ok, baseline}} -> {:ok, baseline}
      _ -> @unavailable
    end
  rescue
    _error in [Postgrex.Error, DBConnection.ConnectionError] -> @unavailable
  end

  defp current_basis(_, _, _), do: @unavailable

  defp locked_basis(subject, credentials, {scope, owner, version, decision_id}) do
    with {:ok, basis} <- FP004Lab.fixture_basis(subject, credentials),
         {:ok, _} <- Protocol.current_locked(scope, owner, version, decision_id) do
      {:ok, {subject, basis}}
    else
      _ -> :unavailable
    end
  end
end
