# Run against compiled production modules without starting the application.
:prod = Mix.env()
{:module, NewYou.Temperament} = Code.ensure_loaded(NewYou.Temperament)

for operation <- [:publish_candidate, :eligible_version, :retire_candidate, :withdraw_candidate] do
  false = function_exported?(NewYou.Temperament, operation, 2)
end

for module <- [NewYou.Temperament.Publications, NewYou.Content.AssessmentRelease] do
  false = Code.ensure_loaded?(module)
end

for resource <- [
      NewYou.Temperament.AssessmentPublication,
      NewYou.Content.AssessmentPublication,
      NewYou.Audit.AssessmentPublication
    ] do
  nil = Ash.Resource.Info.action(resource, :record)
end

nil = Ash.Resource.Info.action(NewYou.Identity.IdentityGrant, :provision_fixture_assessment)

false =
  NewYou.Identity.IdentityGrant.permits?(
    %{role: :assessment_publisher, scope: :publish},
    :assessment_review
  )

IO.puts("WELL-330 production activation and fixture grant surfaces absent PASS")
