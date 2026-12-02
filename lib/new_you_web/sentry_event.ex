defmodule NewYouWeb.SentryEvent do
  @moduledoc false

  alias Sentry.Event
  alias Sentry.Interfaces.{Exception, Stacktrace}
  alias Sentry.Interfaces.Stacktrace.Frame

  @doc false
  @spec sanitize(Event.t()) :: Event.t() | nil
  def sanitize(%Event{exception: [%Exception{} = exception | _]} = event) do
    # Rebuild from an allowlist so new SDK fields do not become exported context.
    %Event{
      event_id: event.event_id,
      timestamp: event.timestamp,
      environment: "development",
      level: :error,
      exception: [
        %Exception{
          type: "Phoenix endpoint error",
          value: "Unhandled Phoenix endpoint exception",
          stacktrace: sanitize_stacktrace(exception.stacktrace)
        }
      ]
    }
  end

  def sanitize(%Event{}), do: nil

  defp sanitize_stacktrace(%Stacktrace{frames: frames}) do
    %Stacktrace{frames: Enum.flat_map(frames, &sanitize_frame/1)}
  end

  defp sanitize_stacktrace(nil), do: nil

  defp sanitize_frame(%Frame{in_app: true, filename: filename} = frame)
       when is_binary(filename) do
    [
      %Frame{
        module: inspect(frame.module),
        function: frame.function,
        filename: Path.basename(filename),
        lineno: frame.lineno,
        in_app: true
      }
    ]
  end

  defp sanitize_frame(%Frame{}), do: []
end
