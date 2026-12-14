alias Ecto.Adapters.SQL.Sandbox
alias NewYou.Temperament.{Candidate, CandidateReview, CandidatePackage, CandidateApproval}
alias NewYou.Repo
require Ash.Query

request = IO.gets("") |> String.trim()
:ok = Sandbox.checkout(Repo, sandbox: false)

try do
  review = Ash.get!(CandidateReview, request, authorize?: false)
  candidate = Ash.get!(Candidate, review.candidate_id, authorize?: false)
  digest = review.digest
  ^digest = candidate.digest
  {:ok, ^digest} = CandidatePackage.validate(candidate.subject)

  [_] =
    CandidateApproval |> Ash.Query.filter(review_id == ^request) |> Ash.read!(authorize?: false)

  :ok = NewYou.Audit.require_candidate_event(review, :reviewed)
  :ok = NewYou.Audit.require_candidate_event(review, :approved)
  IO.puts("S1_COMPLETED")
after
  Sandbox.checkin(Repo)
end
