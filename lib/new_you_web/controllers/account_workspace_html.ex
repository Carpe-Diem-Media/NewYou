defmodule NewYouWeb.AccountWorkspaceHTML do
  use NewYouWeb, :html
  alias NewYouWeb.Components.Design.Link
  alias NewYouWeb.Dashboard

  def show(assigns) do
    menu = assigns.navigation
    query = "?locale=" <> assigns.locale

    assigns =
      assigns
      |> Map.put(:workspace, menu.workspace)
      |> Map.put(:title, Map.fetch!(menu, assigns.section))
      |> Map.put(:label, Map.fetch!(menu.actions, assigns.section))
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
          <div class="desk__panel [&>a]:inline-flex [&>a]:min-h-11 [&>a]:min-w-11 [&>a]:max-w-full [&>a]:items-center [&>a]:break-words">
            <Link.text_link href={@destination}><span class="min-w-0">{@label}</span></Link.text_link>
          </div>
        </Dashboard.shell>
      </body>
    </html>
    """
  end
end
