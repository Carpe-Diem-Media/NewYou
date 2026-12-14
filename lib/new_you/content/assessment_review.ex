if Mix.env() == :test do
  defmodule NewYou.Content.AssessmentReview do
    @moduledoc """
    Independent synthetic content decisions on a Temperament version. A language
    decision attests equivalent intent and option meanings for that exact pair
    of translations. It cannot grant methodology or publication authority.
    """
    alias NewYou.Temperament.Candidates
    @scopes [:content, :en, :af, :editorial]
    @type scope :: :content | :en | :af | :editorial

    @doc "Compare the complete bilingual subject and record a scoped review."
    @spec review(map(), scope(), Ecto.UUID.t(), map(), Ecto.UUID.t()) ::
            {:ok, map()} | {:error, :unavailable}
    def review(access, scope, id, subject, request) when scope in @scopes,
      do: Candidates.review(access, id, subject, request, scope)

    def review(_, _, _, _, _), do: {:error, :unavailable}

    @doc "Confirm the reviewed meaning or content for this scope and digest only."
    @spec approve(map(), scope(), Ecto.UUID.t(), String.t()) ::
            {:ok, map()} | {:error, :unavailable}
    def approve(access, scope, request, digest) when scope in @scopes,
      do: Candidates.approve(access, request, digest, scope)

    def approve(_, _, _, _), do: {:error, :unavailable}
  end
end
