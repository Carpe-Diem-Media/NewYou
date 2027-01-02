# Actual compiled DEV/PROD nonactivation. No application or database start.
true = Mix.env() in [:dev, :prod]
{:module, NewYou.Temperament} = Code.ensure_loaded(NewYou.Temperament)
false = function_exported?(NewYou.Temperament, :list_retained_delivery_metadata, 2)
false = Code.ensure_loaded?(NewYou.Temperament.HistoryMetadata)
false = Code.ensure_loaded?(NewYou.Temperament.Attempts)
false = Code.ensure_loaded?(NewYou.Temperament.Deliveries)
resource = NewYou.Temperament.AssessmentDeliveryHistory
true = resource in Ash.Domain.Info.resources(NewYou.Temperament)
[action] = Ash.Resource.Info.actions(resource)
:read = action.name
false = action.public?
nil = Process.whereis(NewYou.Repo)
IO.puts("WELL-630 PASS: neutral history owner unavailable in #{Mix.env()}")
