true = Mix.env() in [:dev, :prod]
nil = Process.whereis(NewYou.Repo)

for {module, function, arity} <- [
      {NewYou.Health, :record_intake_assertion, 3},
      {NewYou.Health, :intake_progress, 2},
      {NewYou.Health.Assertions, :record_intake, 3},
      {NewYou.Health.Assertions, :intake_progress, 2},
      {NewYou.Health.IntakeCatalogue, :project, 1},
      {NewYou.Health.IntakeCatalogue, :activation_id, 1}
    ] do
  true = Code.ensure_loaded?(module)
  false = function_exported?(module, function, arity)
end

for action <- [:record, :erase],
    do: nil = Ash.Resource.Info.action(NewYou.Health.Assertion, action)

nil = Process.whereis(NewYou.Repo)
IO.puts("WELL-608 compiled DEV/PROD structured participation and mutation absent")
