defmodule NewYouWeb.SentryEventTest do
  use ExUnit.Case, async: true

  alias Sentry.Event
  alias Sentry.Interfaces.{Exception, Stacktrace}
  alias Sentry.Interfaces.Stacktrace.Frame

  test "exports only approved error and frame fields" do
    event = %Event{
      event_id: "event-id",
      timestamp: 123,
      environment: "development",
      exception: [
        %Exception{
          type: "RuntimeError",
          value: "sensitive",
          stacktrace: %Stacktrace{
            frames: [
              %Frame{
                module: NewYouWeb.Endpoint,
                in_app: true,
                function: "call/2",
                filename: "/home/local/lib/new_you_web/endpoint.ex",
                lineno: 42,
                vars: %{"argument" => "sensitive"},
                context_line: "sensitive"
              }
            ]
          }
        }
      ],
      extra: %{"details" => "sensitive"},
      server_name: "sensitive",
      user: %{"id" => "sensitive"}
    }

    assert %Event{
             event_id: "event-id",
             timestamp: 123,
             environment: "development",
             exception: [
               %Exception{
                 type: "Phoenix endpoint error",
                 value: "Unhandled Phoenix endpoint exception",
                 stacktrace: %Stacktrace{
                   frames: [
                     %Frame{
                       filename: "endpoint.ex",
                       lineno: 42,
                       vars: nil,
                       context_line: nil
                     }
                   ]
                 }
               }
             ],
             extra: %{},
             server_name: nil,
             user: %{}
           } = NewYouWeb.SentryEvent.sanitize(event)
  end

  test "drops events that have no exception" do
    refute NewYouWeb.SentryEvent.sanitize(%Event{event_id: "event-id", timestamp: 123})
  end
end
