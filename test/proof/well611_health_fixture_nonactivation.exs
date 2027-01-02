false = Mix.env() == :test
false = Code.ensure_loaded?(NewYouWeb.HealthFixtureController)
false = Code.ensure_loaded?(NewYouWeb.HealthFixtureHTML)
true = Code.ensure_loaded?(NewYou.Entitlements)
true = Code.ensure_loaded?(NewYou.Health)
false = function_exported?(NewYou.Entitlements, :health_fixture_purchase, 1)
false = function_exported?(NewYou.Health, :intake_progress, 2)
false = function_exported?(NewYou.Health, :intake_fixture_context, 2)
false = function_exported?(NewYou.Health, :record_bound_intake_assertion, 4)

false =
  Enum.any?(
    Phoenix.Router.routes(NewYouWeb.Router),
    &String.starts_with?(&1.path, "/health-fixture")
  )

nil = Process.whereis(NewYou.Repo)
IO.puts("WELL-611 private Health fixture route and owner interfaces absent outside TEST")
