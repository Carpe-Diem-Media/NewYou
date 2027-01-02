# Actual ordinary compiled DEV/PROD nonactivation. No application or database start.
true = Mix.env() in [:dev, :prod]
nil = Process.whereis(NewYou.Repo)
nil = Process.whereis(NewYouWeb.Endpoint)

for module <- [NewYou.Temperament, NewYou.Temperament.Declarations] do
  true = Code.ensure_loaded?(module)
  false = function_exported?(module, :profile_choice, 3)
  false = function_exported?(module, :confirm_profile_choice, 4)
end

false = Code.ensure_loaded?(NewYou.Temperament.Attempts)
false = Code.ensure_loaded?(NewYou.Temperament.Deliveries)

alias NewYou.Temperament.{CurrentProfileSelection, ProfileChoiceBinding, ProfileSelection}

for resource <- [CurrentProfileSelection, ProfileChoiceBinding] do
  true = resource in Ash.Domain.Info.resources(NewYou.Temperament)
  [action] = Ash.Resource.Info.actions(resource)
  :read = action.name
  false = action.public?
end

nil = Ash.Resource.Info.action(ProfileSelection, :confirm_profile)
nil = Ash.Resource.Info.action(ProfileChoiceBinding, :bind)
%{public?: false} = Ash.Resource.Info.action(ProfileSelection, :select_profile)
nil = Process.whereis(NewYou.Repo)
nil = Process.whereis(NewYouWeb.Endpoint)
IO.puts("WELL641_COMPILED_NONACTIVATION_PASS")
