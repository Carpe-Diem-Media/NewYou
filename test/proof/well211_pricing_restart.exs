alias Ecto.Adapters.SQL.Sandbox
alias NewYou.Audit.{Pricing, PricingAttempt, PricingOutcome}
alias NewYou.Repo
require Ash.Query

request = IO.gets("") |> String.trim()
:ok = Sandbox.checkout(Repo, sandbox: false)

try do
  attempt =
    PricingAttempt |> Ash.Query.filter(request_id == ^request) |> Ash.read_one!(authorize?: false)

  true = attempt.completed
  :ok = Pricing.recover(attempt.id)

  %{outcome: :succeeded} =
    PricingOutcome
    |> Ash.Query.filter(attempt_id == ^attempt.id)
    |> Ash.read_one!(authorize?: false)

  IO.puts("S1_COMPLETED")
after
  Sandbox.checkin(Repo)
end
