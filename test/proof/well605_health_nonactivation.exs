true = Mix.env() in [:dev, :prod]
nil = Process.whereis(NewYou.Repo)

for {module, function, arity} <- [
      {NewYou.Health, :record_assertion, 3},
      {NewYou.Health, :assertion_history, 2},
      {NewYou.Health, :erase_assertions_locked, 1},
      {NewYou.Health.Assertions, :record, 3},
      {NewYou.Health.Assertions, :history, 2},
      {NewYou.Entitlements, :locked_health_storage_source, 1}
    ] do
  true = Code.ensure_loaded?(module)
  false = function_exported?(module, function, arity)
end

for action <- [:record, :erase],
    do: nil = Ash.Resource.Info.action(NewYou.Health.Assertion, action)

for action <- [:allow_health_storage, :withdraw_health_storage],
    do: nil = Ash.Resource.Info.action(NewYou.Privacy.SyntheticDeletionScope, action)

nil = Process.whereis(NewYou.Repo)
IO.puts("WELL-605 TEST Health authority, mutation and disclosure absent outside TEST")
