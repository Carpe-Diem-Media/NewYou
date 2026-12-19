defmodule NewYouWeb.AccountWorkspaceHTML do
  use NewYouWeb, :html
  alias NewYouWeb.Dashboard

  # Exact owner-approved menu labels: WELL-346, 0f3b30c2-ddd7-43a2-8783-29fb27951440.
  @menu %{
    "en" => %{workspace: "My account", profile: "Profile", security: "Security"},
    "af" => %{workspace: "My rekening", profile: "Profiel", security: "Sekuriteit"}
  }

  def show(assigns) do
    menu = Map.fetch!(@menu, assigns.locale)
    query = "?locale=" <> assigns.locale

    assigns =
      assigns
      |> Map.put(:workspace, menu.workspace)
      |> Map.put(:title, Map.fetch!(menu, assigns.section))
      |> Map.put(:links, [
        {menu.profile, "hero-user", "/account/profile" <> query},
        {menu.security, "hero-shield-check", "/account/security" <> query}
      ])
      |> Map.put(
        :destination,
        if(assigns.section == :profile, do: "/primary-email-change", else: "/session/manage") <>
          query
      )

    ~H"""
    <!DOCTYPE html>
    <html lang={@locale}>
      <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width, initial-scale=1" />
        <title>{@title} · {@workspace}</title>
        <link rel="stylesheet" href={~p"/assets/css/app.css"} />
      </head>
      <body>
        <Dashboard.shell
          workspace={@workspace}
          title={@title}
          language={@locale}
          links={@links}
          static_navigation
        >
          <div class="desk__panel">
            <a class="inline-flex min-h-11 items-center underline" href={@destination}>{@label}</a>
          </div>
        </Dashboard.shell>
      </body>
    </html>
    """
  end
end
