defmodule NewYou.CampaignWatcherConfigTest do
  use ExUnit.Case, async: true

  # Read the real configuration in a separate VM so the binding probe can be
  # isolated without changing the running application's configuration.
  @config_probe ~S'''
  Mix.start()
  Mix.env(:dev)
  Code.compiler_options(no_warn_undefined: :all)
  source = File.read!("lib/new_you/campaign_binding.ex")
  Code.compile_string(String.replace(source, "defmodule NewYou.CampaignBinding", "defmodule ProbeBindingOptions"))
  defmodule NewYou.CampaignBinding do
    def load!(:dev), do: if(System.get_env("WATCHER_CONFIG_CAMPAIGN") == "yes", do: %{id: :synthetic})
    defdelegate receiver_options(enabled?), to: ProbeBindingOptions
    def arm_expiry!(_), do: :ok
    def probe!(_), do: :ok
    def repo_options(_), do: [hostname: "127.0.0.1"]
  end
  local_source = File.read!("lib/new_you/local_config.ex")
  Code.compile_string(String.replace(local_source, "defmodule NewYou.LocalConfig", "defmodule ProbeLocalConfig"))
  defmodule NewYou.LocalConfig do
    defdelegate verify_runtime_context!(env), to: ProbeLocalConfig
    def repo(:dev), do: [hostname: "localhost"]
    def port(_, _), do: 4000
  end
  defmodule NewYou.Communications.Keyring do
    def from_environment(_, _), do: :error
  end
  base = Config.Reader.read!("config/dev.exs", env: :dev)
  runtime = Config.Reader.read!("config/runtime.exs", env: :dev)
  config = Config.Reader.merge(base, runtime)
  endpoint = config |> Keyword.fetch!(:new_you) |> Keyword.fetch!(NewYouWeb.Endpoint)
  watchers = if is_list(endpoint[:watchers]), do: Enum.map(Keyword.keys(endpoint[:watchers]), &Atom.to_string/1)
  result = {watchers, endpoint[:force_watchers], endpoint[:server], endpoint[:http][:ip]}
  IO.puts(Base.encode64(:erlang.term_to_binary(result)))
  '''

  defp endpoint_config(campaign?, receiver \\ nil) do
    {output, status} =
      System.cmd(System.find_executable("elixir"), ["-e", @config_probe],
        env: [
          {"WATCHER_CONFIG_CAMPAIGN", if(campaign?, do: "yes", else: "no")},
          {"ERL_FLAGS", "+S 2:2"},
          {"PHX_SERVER", nil},
          # This is a synthetic config-reader VM with a stub repo, never an
          # actual DEV child of canonical TEST. Retain the real runtime guard
          # while isolating this intentionally separate simulation.
          {"NEWYOU_EXECUTION_LANE", nil},
          {"NEWYOU_DUAL_LANE_LEASE", nil},
          {"NEWYOU_DUAL_GENERATION", nil},
          {"NEWYOU_DISPOSABLE_TEST_ID", nil},
          {"NEWYOU_CAMPAIGN_SIGNED_RECEIVER", receiver}
        ],
        stderr_to_stdout: true
      )

    assert status == 0, output
    output |> String.trim() |> Base.decode64!() |> :erlang.binary_to_term([:safe])
  end

  test "campaign mode clears inherited watchers and disables forced startup" do
    assert {nil, false, false, _} = endpoint_config(true)
  end

  test "ordinary development retains its asset watchers" do
    assert {["esbuild", "tailwind"], nil, _, _} = endpoint_config(false)
  end

  test "signed receiver opt-in enables only a loopback campaign listener" do
    assert {nil, false, true, {127, 0, 0, 1}} = endpoint_config(true, "true")
    assert {nil, false, false, _} = endpoint_config(true, "1")
  end

  defmodule ProbeEndpoint do
    def __sockets__, do: []
  end

  test "Phoenix schedules no watcher children for the campaign endpoint" do
    {watchers, force_watchers, server, _} = endpoint_config(true)
    app = :campaign_watcher_config_probe

    Application.put_env(app, ProbeEndpoint,
      watchers: watchers,
      force_watchers: force_watchers,
      server: server
    )

    on_exit(fn -> Application.delete_env(app, ProbeEndpoint) end)

    {:ok, {_, children}} = Phoenix.Endpoint.Supervisor.init({app, ProbeEndpoint, []})
    refute Enum.any?(children, &match?(%{start: {Phoenix.Endpoint.Watcher, _, _}}, &1))

    Application.put_env(app, ProbeEndpoint,
      server: false,
      force_watchers: true,
      watchers: [probe: {System, :cmd, ["true", []]}]
    )

    {:ok, {_, children}} = Phoenix.Endpoint.Supervisor.init({app, ProbeEndpoint, []})
    assert Enum.any?(children, &match?(%{start: {Phoenix.Endpoint.Watcher, _, _}}, &1))
  end
end
