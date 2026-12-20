defmodule FP345Lab.Assessment do
  @moduledoc """
  Disposable bridge for the pinned FP-003 drafts. Resolve the approved
  candidate from the participant's own live attempt. No answers, labels,
  feedback or numerical scores are copied to a plan.
  """
  alias FP005Lab.WorkspaceStore
  alias NewYou.Temperament
  alias NewYou.Temperament.{Attempt, Candidate, SubmissionInput}

  def review(ctx, id, revision) do
    WorkspaceStore.run(ctx, :read, fn _, _ ->
      with {:ok, package, saved} <- load(ctx, id, revision) do
        SubmissionInput.review(package, saved.binding, saved.locale, revision, saved)
      end
    end)
  end

  def attach(ctx, version, id, revision) when is_integer(version) do
    WorkspaceStore.run(ctx, version, fn state, _ ->
      with true <- state.status in [:intake, :incomplete] and not is_nil(state.assessment),
           {:ok, package, saved} <- load(ctx, id, revision),
           {:ok, _} <-
             SubmissionInput.review(package, saved.binding, saved.locale, revision, saved),
           {:ok, score} <-
             SubmissionInput.score(package, saved.binding, saved.locale, revision, saved) do
        assessment = %{
          attempt: id,
          revision: revision,
          method: score.pin,
          locale: saved.locale,
          preferred: preference(score.distribution.rank_groups)
        }

        {:ok, %{state | assessment: assessment}}
      else
        _ -> {:error, :denied}
      end
    end)
  end

  # A deterministic variation of menu order for testing data flow only.
  # No interpretation, tie-break, calorie change or safety override.
  defp preference([leading | _]) do
    if MapSet.equal?(leading, MapSet.new(["b"])), do: "recipe-b", else: "recipe-a"
  end

  defp load(ctx, id, revision) do
    with {:ok, %{id: ^id, revision: ^revision} = saved} <-
           Temperament.resume_attempt(ctx.session, id),
         {:ok, %{purchase_id: purchase, recipient_id: subject}}
         when purchase == ctx.purchase_id and subject == ctx.subject <-
           Ash.get(Attempt, id, authorize?: false),
         {:ok, %{subject: package, digest: digest}} when digest == saved.binding.digest <-
           Ash.get(Candidate, saved.binding.id, authorize?: false) do
      {:ok, package, saved}
    else
      _ -> {:error, :denied}
    end
  end
end
