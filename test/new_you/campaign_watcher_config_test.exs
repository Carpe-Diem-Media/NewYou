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
  # Use the real persistent-profile binding with its opt-in deliberately
  # absent. The simulated receiver/repo remain isolated and never start a DB.
  Code.require_file("lib/new_you/dot_database_binding.ex")
  defmodule NewYou.LocalConfig do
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
      System.cmd(
        System.find_executable("elixir"),
        ["-pa", Path.dirname(List.to_string(:code.which(Jason))), "-e", @config_probe],
        env: [
          {"WATCHER_CONFIG_CAMPAIGN", if(campaign?, do: "yes", else: "no")},
          {"ERL_FLAGS", "+S 2:2"},
          {"PHX_SERVER", nil},
          {"NEWYOU_DOT_DB_RECORD", nil},
          {"NEWYOU_DOT_DB_RECORD_SHA256", nil},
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
