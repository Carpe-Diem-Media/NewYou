true = Mix.env() in [:dev, :prod]
nil = Process.whereis(NewYou.Repo)

for module <- [
      NewYouWeb.AssessmentJourneyLive,
      NewYouWeb.AssessmentJourneyTransport,
      NewYouWeb.AssessmentJourneyCopy,
      NewYouWeb.AssessmentDeliveredReport
    ] do
  false = Code.ensure_loaded?(module)
end

true = Code.ensure_loaded?(NewYou.Temperament)

for {name, arity} <- [
      external_participant_assessment: 3,
      external_participant_review: 4,
      external_participant_pending: 3
    ] do
  false = function_exported?(NewYou.Temperament, name, arity)
end

for route <- ["/participant", "/participant-external"],
    locale <- ["en", "af"],
    suffix <- ["", "/assessment"] do
  path = "#{route}/#{locale}#{suffix}"

  %Plug.Conn{status: 404} =
    :get
    |> Plug.Test.conn(path)
    |> NewYouWeb.RegistrationBoundary.call([])

  IO.puts("#{Mix.env()} GET #{path} 404")
end

nil = Process.whereis(NewYou.Repo)
