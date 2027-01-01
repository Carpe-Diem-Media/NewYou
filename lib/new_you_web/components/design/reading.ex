defmodule NewYouWeb.Components.Design.Reading do
  @moduledoc """
  A versioned, presentation-only reading layout with one plain-text body.

  Version "1" fixes the layout and its plain-text renderer at version 1. The
  single body position follows the heading; there are no configurable slots or
  styles. English and Afrikaans are supported without fallback.

  The caller must resolve and authorize the exact content and locale before
  rendering. Rendering does not publish content or award completion, progress,
  or credit. This component does not establish eligibility.
  """
  use Phoenix.Component

  attr :version, :string, required: true
  attr :locale, :string, required: true
  attr :heading, :string, required: true
  attr :text, :string, required: true

  @doc "Renders version 1 with a single first body position; unsupported inputs render nothing."
  def reading(%{version: "1", locale: locale, heading: heading, text: text} = assigns)
      when locale in ["en", "af"] and is_binary(heading) and byte_size(heading) > 0 and
             is_binary(text) and byte_size(text) > 0 do
    if Map.keys(assigns) -- [:__changed__, :__given__, :version, :locale, :heading, :text] == [] do
      render_reading(assigns)
    else
      ~H""
    end
  end

  def reading(assigns), do: ~H""

  defp render_reading(assigns) do
    ~H"""
    <article class="ds-prose" lang={@locale}>
      <h1>{@heading}</h1>
      <.plain_text text={@text} />
    </article>
    """
  end

  attr :text, :string, required: true
  defp plain_text(assigns), do: ~H"<p>{@text}</p>"
end
