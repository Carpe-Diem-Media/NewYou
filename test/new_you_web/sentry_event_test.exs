defmodule NewYouWeb.SentryEventTest do
  use ExUnit.Case, async: true

  alias Sentry.{Client, Event}
  alias Sentry.Interfaces.Request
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
      request: %Request{
        url: "https://example.invalid/sensitive",
        headers: %{"authorization" => "sensitive"},
        data: %{"health" => "sensitive"}
      },
      tags: %{"execution" => "sensitive"},
      extra: %{"details" => "sensitive"},
      server_name: "sensitive",
      user: %{"id" => "sensitive"}
    }

    sanitized = NewYouWeb.SentryEvent.sanitize(event)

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
           } = sanitized

    payload = sanitized |> Client.render_event() |> Jason.encode!()
    refute payload =~ "sensitive"
    refute payload =~ "/home/local/"
    assert payload =~ "endpoint.ex"
  end

  test "ordinary TEST execution leaves the exporter disabled" do
    assert is_nil(Sentry.Config.dsn())
  end

  test "ordinary endpoint responses are unaffected by Sentry capture" do
    conn =
      :get
      |> Plug.Test.conn("/unknown-sentry-test-route")
      |> NewYouWeb.Endpoint.call(NewYouWeb.Endpoint.init([]))

    assert conn.status == 404
  end

  test "drops events that have no exception" do
    refute NewYouWeb.SentryEvent.sanitize(%Event{event_id: "event-id", timestamp: 123})
  end
end
