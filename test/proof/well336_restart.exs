alias Ecto.Adapters.SQL.Sandbox
alias NewYou.{Communications, Repo, Communications.AssessmentReminder}
:test = Mix.env()
%{"id" => id, "expected" => expected} = Jason.decode!(IO.gets(""))
:ok = Sandbox.checkout(Repo, sandbox: false)

try do
  prior = Ash.get!(AssessmentReminder, id, authorize?: false, error?: false)
  ^expected = if prior, do: Atom.to_string(prior.outcome), else: "pending"
  {:ok, :posted} = Communications.execute_assessment_warning(id)
  %{outcome: :posted} = Ash.get!(AssessmentReminder, id, authorize?: false)
  IO.puts("S1_COMPLETED")
after
  Sandbox.checkin(Repo)
end
