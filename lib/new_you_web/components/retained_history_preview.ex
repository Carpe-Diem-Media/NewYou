if Mix.env() == :test do
  defmodule NewYouWeb.RetainedHistoryPreview do
    @moduledoc """
    Passive, unmounted TEST rendering of one bounded fictional history page.

    Each already-projected row supplies its exact locale, source tag, display
    label and explicit current flag. A caller must not pass raw records. This
    component neither discovers a source nor decides which entry is current.
    Limits apply to one supplied presentation, not a history or pagination API.
    These fixture labels are not approval of the live participant copy.
    """
    use Phoenix.Component

    @max_rows 25
    @max_label_bytes 128
    @copy %{
      "en" => %{
        caption: "Profile history",
        entry: "Entry",
        source: "Source",
        current: "Current choice",
        declared: "Declared profile",
        digital: "Digital assessment",
        yes: "Yes",
        no: "No",
        empty: "No history entries."
      },
      "af" => %{
        caption: "Profielgeskiedenis",
        entry: "Inskrywing",
        source: "Bron",
        current: "Huidige keuse",
        declared: "Verklaarde profiel",
        digital: "Digitale assessering",
        yes: "Ja",
        no: "Nee",
        empty: "Geen inskrywings in jou geskiedenis nie."
      }
    }

    attr :locale, :string, required: true
    attr :rows, :list, required: true

    def history(assigns) do
      copy = Map.get(@copy, assigns.locale)
      show? = not is_nil(copy) and valid_page?(assigns.rows, assigns.locale, @max_rows, false)
      assigns = assign(assigns, copy: copy, show?: show?)

      ~H"""
      <p :if={@show? and @rows == []} lang={@locale} role="status">{@copy.empty}</p>
      <div
        :if={@show? and @rows != []}
        lang={@locale}
        class="desk__table"
        tabindex="0"
        role="region"
        aria-label={@copy.caption}
      >
        <table>
          <caption>{@copy.caption}</caption>
          <thead>
            <tr>
              <th scope="col">{@copy.entry}</th>
              <th scope="col">{@copy.source}</th>
              <th scope="col">{@copy.current}</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={row <- @rows}>
              <th scope="row">{row.label}</th>
              <td>{Map.fetch!(@copy, row.source)}</td>
              <td>{if row.current?, do: @copy.yes, else: @copy.no}</td>
            </tr>
          </tbody>
        </table>
      </div>
      """
    end

    defp valid_page?([], _, _, _), do: true

    defp valid_page?(
           [%{locale: locale, source: source, label: label, current?: current?} = row | rest],
           locale,
           remaining,
           seen_current?
         )
         when remaining > 0 and map_size(row) == 4 and source in [:declared, :digital] and
                is_boolean(current?) do
      not (current? and seen_current?) and label?(label) and
        valid_page?(rest, locale, remaining - 1, seen_current? or current?)
    end

    defp valid_page?(_, _, _, _), do: false

    defp label?(label) when is_binary(label) and byte_size(label) in 1..@max_label_bytes do
      String.valid?(label) and String.trim(label) != "" and
        not String.contains?(label, ["\0", "\r", "\n"])
    end

    defp label?(_), do: false
  end
end
