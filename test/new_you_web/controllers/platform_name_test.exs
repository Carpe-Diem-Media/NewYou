defmodule NewYouWeb.PlatformNameTest do
  use NewYouWeb.ConnCase, async: false

  # Read the actual production config in a separate no-application VM. The
  # canonical TEST parent keeps its live lane markers and configuration.
  @platform_runtime_probe ~S'''
  import ExUnit.Assertions

  for value <- [nil, "", "  ", "Development Platform", " Test Platform "] do
    if value,
      do: System.put_env("PLATFORM_NAME", value),
      else: System.delete_env("PLATFORM_NAME")

    assert_raise RuntimeError, ~r/PLATFORM_NAME/, fn ->
      Config.Reader.read!("config/runtime.exs", env: :prod)
    end
  end
  '''

  test "production runtime rejects a missing or development platform name" do
    code_paths = Enum.flat_map(:code.get_path(), &["-pa", to_string(&1)])

    {output, status} =
      System.cmd(
        System.find_executable("elixir"),
        ["--erl", "+S 2:2"] ++ code_paths ++ ["-e", @platform_runtime_probe],
        env: [
          {"NEWYOU_EXECUTION_LANE", nil},
          {"NEWYOU_DUAL_LANE_LEASE", nil},
          {"NEWYOU_DUAL_GENERATION", nil},
          {"NEWYOU_DISPOSABLE_TEST_ID", nil},
          {"NEWYOU_DOT_DB_RECORD", nil},
          {"NEWYOU_DOT_DB_RECORD_SHA256", nil},
          {"DATABASE_URL", nil},
          {"SECRET_KEY_BASE", nil}
        ],
        stderr_to_stdout: true
      )

    assert status == 0, output
  end

  test "the test environment has an explicit non-production name" do
    assert NewYou.platform_name() == "Test Platform"
    assert Application.spec(:new_you, :modules) |> Enum.member?(NewYou)
  end

  test "the page title uses the configured platform name", %{conn: conn} do
    original = Application.fetch_env!(:new_you, :platform_name)
    previous_entry = Application.fetch_env(:new_you, :fp001_development_entry)

    on_exit(fn ->
      Application.put_env(:new_you, :platform_name, original)

      case previous_entry do
        {:ok, value} -> Application.put_env(:new_you, :fp001_development_entry, value)
        :error -> Application.delete_env(:new_you, :fp001_development_entry)
      end
    end)

    Application.put_env(:new_you, :platform_name, "Example Public Name")
    Application.put_env(:new_you, :fp001_development_entry, true)

    title =
      NewYouWeb.CopyRegistry.text!("identity.registration.title", "en", %{
        "platform_name" => "Example Public Name"
      })

    assert html_response(get(conn, ~p"/"), 200) =~ ">#{title}</title>"
  end
end
