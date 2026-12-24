true = Mix.env() in [:dev, :prod]
nil = Process.whereis(NewYou.Repo)

for module <- [
      NewYouWeb.AssessmentJourneyLive,
      NewYouWeb.AssessmentJourneyTransport,
      NewYouWeb.AssessmentJourneyCopy
    ] do
  false = Code.ensure_loaded?(module)
end

for locale <- ["en", "af"], suffix <- ["", "/assessment"] do
  path = "/participant/#{locale}#{suffix}"

  %Plug.Conn{status: 404} =
    :get
    |> Plug.Test.conn(path)
    |> NewYouWeb.RegistrationBoundary.call([])

  IO.puts("#{Mix.env()} GET #{path} 404")
end

nil = Process.whereis(NewYou.Repo)
