:prod = Mix.env()
Code.require_file("well330_release.exs", __DIR__)
false = Code.ensure_loaded?(NewYou.Temperament.Operator)
false = Code.ensure_loaded?(NewYouWeb.MethodologyController)
false = Code.ensure_loaded?(NewYouWeb.MethodologyHTML)
nil = Ash.Resource.Info.action(NewYou.Audit.AssessmentDisclosure, :admit)
nil = Ash.Resource.Info.action(NewYou.Audit.AssessmentDisclosureOutcome, :settle)

for method <- ["GET", "POST"] do
  :error =
    Phoenix.Router.route_info(NewYouWeb.Router, method, "/operations/methodology/en", "localhost")
end

IO.puts("WELL-333 production operator routes, read, disclosure and action absent PASS")
