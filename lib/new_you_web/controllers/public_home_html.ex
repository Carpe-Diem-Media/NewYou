defmodule NewYouWeb.PublicHomeHTML do
  use NewYouWeb, :html
  alias NewYouWeb.{PublicHomeSections, PublicShell}

  def show(assigns) do
    ~H"""
    <PublicShell.shell
      copy={@copy}
      locale={@locale}
      status={@status}
      register={@register}
      login={@login}
      legal={@legal}
    >
      <PublicHomeSections.page
        copy={@copy}
        locale={@locale}
        register={@register}
        registration_unavailable={!@legal}
      />
    </PublicShell.shell>
    """
  end
end
