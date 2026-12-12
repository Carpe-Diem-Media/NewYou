defmodule NewYou.FP004Lab.ExportAudit do
  @moduledoc false
  alias NewYou.FP004Lab.ExportObservation
  require Ash.Query

  def observation(id) do
    ExportObservation |> Ash.Query.filter(admission_id == ^id) |> Ash.read_one(authorize?: false)
  end

  # Only the actual handoff owns the first observation. A replay cannot supply it.
  def record(id, outcome) do
    case observation(id) do
      {:ok, %{outcome: ^outcome} = saved} -> {:ok, saved}
      _ -> {:error, :mismatch}
    end
  end
end
