defmodule NewYouWeb.AccountWorkspaceNavigation do
  @moduledoc "Eligible navigation for the TEST account workspace and its signed-in entry link."

  alias NewYou.Content.{PrimaryEmailChangeBrowserCopy, SessionManagementCopy}
  alias NewYouWeb.{DevelopmentEntry, SignInCopy}

  @test_build Mix.env() == :test

  # Exact owner-approved menu labels: WELL-346, 0f3b30c2-ddd7-43a2-8783-29fb27951440.
  # Landing link: WELL-434, ed5f2d7b-759c-4cca-838c-09e79c179aab.
  @menu %{
    "en" => %{workspace: "My account", profile: "Profile", security: "Security"},
    "af" => %{workspace: "My rekening", profile: "Profiel", security: "Sekuriteit"}
  }

  @doc "Returns the localized menu and action labels when both destinations are available."
  def for_locale(locale) do
    with true <-
           :erlang.andalso(@test_build, DevelopmentEntry.enabled?() and SignInCopy.available?()),
         {:ok, email} <- PrimaryEmailChangeBrowserCopy.load(locale),
         {:ok, profile} <- Map.fetch(email, "identity.change_email.start.title"),
         {:ok, sessions} <- SessionManagementCopy.load(locale),
         {:ok, _} <- SessionManagementCopy.load_devices(locale),
         {:ok, security} <- Map.fetch(sessions, "identity.sessions.page.title") do
      Map.put(Map.fetch!(@menu, locale), :actions, %{profile: profile, security: security})
    else
      _ -> nil
    end
  end
end
