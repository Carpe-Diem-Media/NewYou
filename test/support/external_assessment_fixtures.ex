defmodule NewYou.ExternalAssessmentFixtures do
  @moduledoc "Fictional externally registered TEST assessment inputs; never actual source or method authority."
  @registry :external_assessment_source_receipts
  @axes ~w(axis_w axis_x axis_y axis_z)

  def register(subject, author_id) do
    receipt = subject["receipt"]

    registration = %{
      author_id: author_id,
      ticket: "WELL-607",
      version: subject["version"],
      candidate_digest: hash(subject),
      packet_digest: receipt["packet_digest"],
      method_id: receipt["method_id"],
      method_version: receipt["method_version"],
      method_digest: receipt["method_digest"],
      locale_digests: receipt["locale_digests"]
    }

    Application.put_env(:new_you, @registry, %{receipt["id"] => registration})
  end

  def external_fixture(count \\ 1) when count in 1..128 do
    semantic = Map.new(Enum.zip(~w(o1 o2 o3 o4), @axes))
    ids = Enum.map(1..count, &("q" <> Integer.to_string(&1)))
    locales = %{"en" => String.duplicate("a", 64), "af" => String.duplicate("b", 64)}

    method = %{
      id: "fictional_package",
      version: 1,
      policy: :equal_unit,
      axes: @axes,
      locale_digests: locales,
      questions: Map.new(ids, &{&1, semantic})
    }

    question = %{
      "weight" => 1,
      "options" =>
        Map.new(semantic, fn {id, axis} ->
          {id, %{"weight" => 1, "meaning" => id, "contributions" => %{axis => 1}}}
        end)
    }

    localized = fn label ->
      Map.new(ids, fn question_id ->
        {question_id,
         %{
           "text" => label,
           "options" =>
             Map.new(semantic, fn {id, _axis} ->
               {id, %{"text" => label <> " " <> id, "meaning" => id}}
             end)
         }}
      end)
    end

    subject = %{
      "source" => "external-test-v1",
      "requirements" => ~w(methodology content en af editorial),
      "version" => 1,
      "policy" => %{"kind" => "equal-unit-v1", "axes" => @axes},
      "scored" => ids,
      "questions" => Map.new(ids, &{&1, question}),
      "en" => localized.("Fictional external prompt EN"),
      "af" => localized.("Fictional external prompt AF"),
      "tie_breaks" => [],
      "distance_thresholds" => [],
      "receipt" => %{
        "id" => "fictional_source_receipt",
        "ticket" => "WELL-607",
        "packet_digest" => String.duplicate("c", 64),
        "method_id" => method.id,
        "method_version" => method.version,
        "method_digest" => hash(method),
        "locale_digests" => locales
      }
    }

    {subject, method}
  end

  defp hash(value),
    do:
      :crypto.hash(:sha256, :erlang.term_to_binary(value, [:deterministic]))
      |> Base.encode16(case: :lower)
end
