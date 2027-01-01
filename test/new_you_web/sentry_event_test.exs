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

  test "the configured endpoint exports a sanitized envelope to an offline failing transport" do
    code_paths = Enum.flat_map(:code.get_path(), &["-pa", to_string(&1)])

    # This child evaluates configuration with synthetic values and never starts Repo.
    env = [
      {"NEWYOU_EXECUTION_LANE", nil},
      {"NEWYOU_DUAL_LANE_LEASE", nil},
      {"NEWYOU_DUAL_GENERATION", nil},
      {"NEWYOU_DOT_DB_RECORD", nil},
      {"NEWYOU_DOT_DB_RECORD_SHA256", nil},
      {"NEWYOU_DISPOSABLE_TEST_ID", nil},
      {"NEWYOU_SENTRY_DSN", "https://synthetic@example.invalid/1"},
      {"SENTRY_DSN", "https://conventional@example.invalid/2"},
      {"NEW_YOU_PORT", if(File.regular?(".git"), do: "4239", else: "4220")},
      {"PLATFORM_NAME", "Synthetic Sentry Proof"},
      {"DATABASE_URL", "ecto://synthetic@127.0.0.1/unused"},
      {"SECRET_KEY_BASE", "synthetic-config-evaluation-only"},
      {"DEV_DATABASE_HOST", "127.0.0.1"},
      {"DEV_DATABASE_PORT", "55432"},
      {"DEV_DATABASE_USERNAME", "new_you_dev"},
      {"DEV_DATABASE_NAME", "new_you_dev"},
      {"DEV_DATABASE_PASSWORD", "synthetic-config-evaluation-only"},
      {"TEST_DATABASE_HOST", "127.0.0.1"},
      {"TEST_DATABASE_PORT", "55433"},
      {"TEST_DATABASE_USERNAME", "new_you_test"},
      {"TEST_DATABASE_NAME", "new_you_test"},
      {"TEST_DATABASE_PASSWORD", "synthetic-config-evaluation-only"}
    ]

    {output, status} =
      System.cmd(
        System.find_executable("elixir"),
        ["--erl", "+S 2:2"] ++ code_paths ++ ["test/support/proof/sentry_capture.exs"],
        env: env,
        stderr_to_stdout: true
      )

    assert status == 0, output
  end

  test "drops events that have no exception" do
    refute NewYouWeb.SentryEvent.sanitize(%Event{event_id: "event-id", timestamp: 123})
  end
end
