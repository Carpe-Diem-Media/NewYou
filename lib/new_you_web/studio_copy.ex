if Mix.env() == :test do
  defmodule NewYouWeb.StudioCopy do
    @moduledoc false
    # MG-472-01 covers this local pair only. Withdraw either language as a unit.
    @pair %{
      :source => :new_you_original,
      :rights => :internal_only,
      :placement => :test_operations_studio,
      :review => "MG-472-01",
      :purpose => :class_c_mechanical_controls,
      :withdrawn => false,
      "en" =>
        {"studio.en.1",
         %{
           operations: "Operations",
           overview: "Overview",
           studio: "Learning Studio",
           programme: "Programme",
           name: "Private working name",
           change: "Change private working name",
           back: "Back to Operations",
           changed: "Private working name changed.",
           failed: "Check the private working name."
         }},
      "af" =>
        {"studio.af.1",
         %{
           operations: "Bedrywighede",
           overview: "Oorsig",
           studio: "Leerstudio",
           programme: "Program",
           name: "Privaat werknaam",
           change: "Verander privaat werknaam",
           back: "Terug na bedrywighede",
           changed: "Privaat werknaam verander.",
           failed: "Gaan die privaat werknaam na."
         }}
    }

    # Pin the local review to both texts and their eligibility metadata.
    @digest :crypto.hash(:sha256, :erlang.term_to_binary(@pair, [:deterministic]))
            |> Base.encode16(case: :lower)
    unless @digest == "5bcc76f5ae0fb092acf172b9a3b7e00e413866d419a3f29ce67b08e18948ba14",
      do: raise("Studio copy changed outside its paired review")

    def fetch(locale) when locale in ["en", "af"] do
      case Application.get_env(:new_you, :studio_copy, @pair) do
        @pair -> {:ok, elem(Map.fetch!(@pair, locale), 1)}
        _ -> :error
      end
    end

    def fetch(_), do: :error
  end
end
