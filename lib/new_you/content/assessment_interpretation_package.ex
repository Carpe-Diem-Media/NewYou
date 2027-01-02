if Mix.env() == :test do
  defmodule NewYou.Content.AssessmentInterpretationPackage do
    @moduledoc """
    Closed fictional report interpretation corpus for native TEST owner proof.
    The pair contains nine independently bound authored section texts; a
    report materializes those bytes and the result's three score sections.
    It is not real interpretation, medical, nutritional, faith or product advice.
    """

    @texts %{
      "en" => %{
        "strengths" => "In the fictional example, A notices details in a drawing.",
        "vulnerabilities" => "In the story, A finds the change of scene surprising.",
        "stress_response" => "The fictional character pauses when the scene changes.",
        "eating_and_health_patterns" =>
          "No food or health facts are inferred for the fictional character.",
        "communication_style" => "In the story, the characters take turns describing a drawing.",
        "practical_health_strategies" => "The fictional exercise makes no health recommendation.",
        "faith_reflection" =>
          "The fictional reflection concerns listening in the story; no belief is inferred.",
        "next_recommended_product" =>
          "The fictional story ends here; it offers no product or purchase.",
        "limitations_and_disclaimer" =>
          "This is a fictional test example, not an assessment of a person. Equal scores remain unresolved."
      },
      "af" => %{
        "strengths" => "In die fiktiewe voorbeeld merk A besonderhede in 'n tekening op.",
        "vulnerabilities" => "In die verhaal verras die verandering van toneel vir A.",
        "stress_response" => "Die fiktiewe karakter wag wanneer die toneel verander.",
        "eating_and_health_patterns" =>
          "Geen eet- of gesondheidsfeite word vir die fiktiewe karakter afgelei nie.",
        "communication_style" => "In die verhaal beskryf die karakters om die beurt 'n tekening.",
        "practical_health_strategies" =>
          "Die fiktiewe oefening maak geen gesondheidsaanbeveling nie.",
        "faith_reflection" =>
          "Die fiktiewe besinning handel oor luister in die verhaal; geen geloof word afgelei nie.",
        "next_recommended_product" =>
          "Die fiktiewe verhaal eindig hier; dit bied geen produk of aankoop aan nie.",
        "limitations_and_disclaimer" =>
          "Dit is 'n fiktiewe toetsvoorbeeld, nie 'n beoordeling van 'n persoon nie. Gelyke tellings bly onbeslis."
      }
    }

    @doc "Exact two-locale, independently versioned neutral fictional content."
    def neutral do
      Enum.reduce(@texts, %{"source" => "neutral-interpretation-test-v1", "version" => 1}, fn
        {locale, texts}, package ->
          sections =
            Map.new(texts, fn {key, text} ->
              {key, %{"text" => text, "digest" => digest(text)}}
            end)

          body = %{"language_version" => locale <> "-interpretation-1", "sections" => sections}
          Map.put(package, locale, Map.put(body, "digest", digest(body)))
      end)
    end

    @doc "Reject arbitrary content or changed bytes rather than fabricating approval."
    def validate(subject) do
      if subject === neutral(), do: {:ok, digest(subject)}, else: {:error, :unavailable}
    end

    @doc false
    def digest(term),
      do:
        Base.encode16(:crypto.hash(:sha256, :erlang.term_to_binary(term, [:deterministic])),
          case: :lower
        )
  end
end
