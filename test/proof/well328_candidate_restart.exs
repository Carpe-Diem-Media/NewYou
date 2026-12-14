alias Ecto.Adapters.SQL.Sandbox
alias NewYou.Temperament.{Candidate, CandidateReview, CandidatePackage, CandidateApproval}
alias NewYou.Repo
require Ash.Query

input = IO.gets("") |> Jason.decode!()
request = input["request"]

Application.put_env(
  :new_you,
  :identity_token_signing_secret,
  Base.decode64!(input["signing_secret"])
)

data = input["access"]

access = %{
  author_id: data["author_id"],
  grant_id: data["grant_id"],
  credentials: %{
    token: data["credentials"]["token"],
    session_id: data["credentials"]["session_id"]
  }
}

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
  # The reads above prove retention only. Replay through the protected owner
  # must still distinguish a current decision from a superseded decision.
  case {input["expected"], NewYou.Temperament.approve_candidate(access, request, digest)} do
    {"current", {:ok, %{id: ^request, digest: ^digest, scope: :methodology}}} -> :ok
    {"stale", {:error, :unavailable}} -> :ok
    _ -> raise "unexpected protected restart result"
  end

  IO.puts("S1_COMPLETED")
after
  Sandbox.checkin(Repo)
end
