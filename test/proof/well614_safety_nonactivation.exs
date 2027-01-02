true = Mix.env() in [:dev, :prod]
nil = Process.whereis(NewYou.Repo)

for {module, function, arity} <- [
      {NewYou.Safety, :basis_candidate, 2},
      {NewYou.Safety, :retain_basis, 3},
      {NewYou.Safety, :current_basis, 2},
      {NewYou.Safety, :erase_bases_locked, 1},
      {NewYou.Safety.Bases, :retain_basis, 3},
      {NewYou.Health, :locked_synthetic_safety_basis, 2}
    ] do
  true = Code.ensure_loaded?(module)
  false = function_exported?(module, function, arity)
end

for action <- [:retain, :erase],
    do: nil = Ash.Resource.Info.action(NewYou.Safety.EvidenceBasis, action)

for action <- [:allow_safety_preparation, :withdraw_safety_preparation],
    do: nil = Ash.Resource.Info.action(NewYou.Privacy.SyntheticDeletionScope, action)

nil = Process.whereis(NewYou.Repo)
IO.puts("WELL-614 compiled DEV/PROD Safety preparation and minimized Health reader absent")
