defmodule NewYou.FP004Lab.LineageReview do
  @moduledoc """
  Disposable, read-only witness for two independently authorized fixture histories.
  A match means owner review is still required, not that reconciliation is authorized.
  No lineage is written or applied. The recheck retains only internal revision evidence.
  """

  alias NewYou.FP004Lab
  alias NewYou.FP004Lab.Authority

  def prepare(left, left_credentials, right, right_credentials) when left != right do
    with {:ok, ^left} <- Ecto.UUID.cast(left),
         {:ok, ^right} <- Ecto.UUID.cast(right),
         {:ok, expected} <- revisions(left, left_credentials, right, right_credentials) do
      {:ok,
       fn current_left, current_right ->
         case revisions(left, current_left, right, current_right) do
           {:ok, ^expected} -> {:ok, :requires_owner_review}
           _ -> {:error, :denied}
         end
       end}
    else
      _ -> {:error, :denied}
    end
  end

  def prepare(_, _, _, _), do: {:error, :denied}

  defp revisions(left, left_credentials, right, right_credentials) do
    # Lock independently authorized sources in deterministic order, even when
    # callers name the same pair in reverse. Never read rows across owners.
    [first, second] =
      Enum.sort_by([{left, left_credentials}, {right, right_credentials}], &elem(&1, 0))

    case Ash.transact(Authority, fn -> locked_revisions(first, second) end) do
      {:ok, {{_, _}, {_, _}} = revisions} -> {:ok, revisions}
      _ -> {:error, :denied}
    end
  end

  defp locked_revisions({first, first_credentials}, {second, second_credentials}) do
    with {:ok, first_revision} <- FP004Lab.fixture_basis(first, first_credentials),
         {:ok, second_revision} <- FP004Lab.fixture_basis(second, second_credentials) do
      {first_revision, second_revision}
    end
  end
end
