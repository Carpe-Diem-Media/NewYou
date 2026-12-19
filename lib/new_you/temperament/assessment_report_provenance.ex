if Mix.env() == :test do
  defmodule NewYou.Temperament.AssessmentReportProvenance do
    @moduledoc """
    Unwired preparation of an original report and an explicit successor for TEST evidence.

    Pins come from the trusted fixture caller. This module neither retrieves reports
    nor determines whether they are lawful, current, available, or approved.
    """

    @unavailable {:error, :unavailable}
    @versions [:assessment_version, :scoring_version]
    @context [:result_ref, :locale | @versions]
    @pins [:report_ref, :language_version, :interpretation_content_version]
    @scope_fields [:original, :successor | @context]
    @report_fields [:generated_on] ++ @context ++ @pins
    @max_identifier_bytes 128

    @doc """
    Keep the exact supplied report records when they match the complete pinned context.

    A successor is never selected or substituted. An absent successor is represented
    by nil in both the trusted fixture context and the supplied report records.
    """
    @spec prepare(term(), term(), term()) ::
            {:ok, %{original: map(), successor: map() | nil}} | {:error, :unavailable}
    def prepare(scope, original, successor) do
      with true <- exact?(scope, @scope_fields),
           true <- context?(scope),
           true <- pinned?(original, scope.original, scope),
           true <- successor?(successor, original, scope) do
        {:ok, %{original: original, successor: successor}}
      else
        _ -> @unavailable
      end
    end

    defp successor?(nil, _, %{successor: nil}), do: true

    defp successor?(successor, original, scope) do
      pinned?(successor, scope.successor, scope) and successor.report_ref != original.report_ref
    end

    defp pinned?(report, pin, scope) do
      exact?(report, @report_fields) and exact?(pin, @pins) and
        Enum.all?(@pins, &identifier?(Map.fetch!(pin, &1))) and
        Map.take(report, @pins) === pin and
        Map.take(report, @context) === Map.take(scope, @context) and
        date?(report.generated_on)
    end

    defp context?(%{locale: locale} = scope) do
      locale in ["en", "af"] and
        Enum.all?([:result_ref | @versions], &identifier?(Map.fetch!(scope, &1)))
    end

    defp exact?(map, keys) when is_map(map) do
      map_size(map) == length(keys) and Enum.all?(keys, &Map.has_key?(map, &1))
    end

    defp exact?(_, _), do: false

    defp identifier?(id) when is_binary(id) and byte_size(id) in 1..@max_identifier_bytes,
      do: String.valid?(id) and String.trim(id) != ""

    defp identifier?(_), do: false

    defp date?(%Date{calendar: Calendar.ISO, year: year, month: month, day: day} = supplied)
         when is_integer(year) and year in -9999..9999 and is_integer(month) and month in 1..12 and
                is_integer(day) and day in 1..31 do
      Date.new(year, month, day) == {:ok, supplied}
    end

    defp date?(_), do: false
  end
end
