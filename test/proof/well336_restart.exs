alias Ecto.Adapters.SQL.Sandbox
alias NewYou.{Communications, Repo, Temperament.Attempt}
:test = Mix.env()
%{"id" => id, "expected" => expected} = Jason.decode!(IO.gets(""))
:ok = Sandbox.checkout(Repo, sandbox: false)

try do
  %{warning: prior} = Ash.get!(Attempt, id, authorize?: false)
  ^expected = Atom.to_string(prior)
  {:ok, :posted} = Communications.execute_assessment_warning(id)
  %{warning: :posted} = Ash.get!(Attempt, id, authorize?: false)
  IO.puts("S1_COMPLETED")
after
  Sandbox.checkin(Repo)
end
