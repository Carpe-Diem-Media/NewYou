defmodule NewYou.MixProject do
  use Mix.Project

  def project do
    [
      app: :new_you,
      version: "0.1.0",
      elixir: "~> 1.20.4",
      elixirc_paths: elixirc_paths(Mix.env()),
      # This proof helper is compiled through test/support, not an ExUnit test.
      test_load_filters: [
        fn path ->
          String.ends_with?(path, "_test.exs") and path != "test/proof/self_test.exs"
        end
      ],
      test_ignore_filters: [
        ~r"^test/proof/(self_test|run|tb001_broken|tb001_inventory_broken|postgresql_probe|p8_09_restart|p8_09_magic_restart|p8_10_restart|p8_11_restart|p8_12_restart|p8_13_restart|p8_14_restart|p8_15_restart|p8_16_restart|p8_17_privacy_restart|well189_plan_payment_production|well189_plan_payment_restart|well189_scheduler_restart|well190_dev_checkout|well292_list|well192_correction_restart|well195_paystack_dispute_restart|well197_admission_restart|well211_pricing_restart|well211_refund_history_restart|well218_hosted_checkout_restart|well218_provider_disabled|well219_payment_restart|well221_refund_restart|well223_dispute_restart|well223_provider_disabled|well235_reconciliation_restart|well235_provider_disabled|well237_provider_disabled|well286_unknown_refund_restart|well328_candidate_restart|well328_candidate_migration|well330_migration|well330_release|well330_restart|well333_release|well333_migration|well333_restart|well336_release|well336_migration|well336_restart|well341_restart|well341_migration|well345_participant_disabled|well603_submission_migration|well607_external_assessment_migration|well605_health_migration|well605_health_nonactivation|well605_health_restart|well609_submission_owner_migration|well609_result_restart|well613_report_owner_migration|well613_report_restart|well618_external_report_restart|well615_external_result_restart|well617_delivery_owner_migration|well617_delivery_restart|well621_external_delivery_restart|well608_intake_migration|well608_intake_nonactivation|well608_intake_restart|well629_external_technical_restart|well630_history_nonactivation|well631_external_terminal_restart|well611_health_fixture_nonactivation|well634_external_owed_restart|well637_external_disputed_restart|well614_safety_migration|well614_safety_nonactivation|well614_safety_restart|well641_profile_choice_restart|well641_profile_choice_migration|well641_profile_choice_nonactivation|fixtures/provider_fixtures)\.exs$"
      ],
      start_permanent: Mix.env() == :prod,
      aliases: aliases(),
      deps: deps(),
      compilers: [:phoenix_live_view] ++ Mix.compilers(),
      listeners: [Phoenix.CodeReloader],
      consolidate_protocols: Mix.env() != :dev,
      usage_rules: usage_rules(),
      dialyzer: dialyzer()
    ]
  end

  # Configuration for the OTP application.
  #
  # Type `mix help compile.app` for more information.
  def application do
    [
      mod: {NewYou.Application, []},
      extra_applications: [:logger, :runtime_tools]
    ]
  end

  def cli do
    [
      preferred_envs: [check: :test, "check.deep": :test, "check.static": :test]
    ]
  end

  # UsageRules runs in skills-only mode: it generates framework and dependency
  # skills under .agents/skills and never writes AGENTS.md (no `file:` key).
  # Regenerate with `mix usage_rules.sync`; verify with `mix usage_rules.sync --check`.
  defp usage_rules do
    [
      skills: [
        location: ".agents/skills",
        deps: [:igniter],
        build: [
          "elixir-otp": [
            description:
              "Use when writing or reviewing Elixir or OTP code: pattern matching, processes, GenServer, supervision, and idiomatic Elixir style.",
            usage_rules: [:elixir, :otp]
          ],
          # Explicit dependency lists, not regexes: a regex would pull in
          # dev-only or test-only packages and make the output depend on the
          # Mix environment that ran the sync.
          "ash-framework": [
            description:
              "Use when working with Ash resources, domains, actions, policies, authentication, data layers, or AshPostgres.",
            usage_rules: [:ash, :ash_postgres]
          ],
          "phoenix-framework": [
            description:
              "Use when working with Phoenix controllers, routers, LiveViews, components, endpoints, or Phoenix.Ecto and Phoenix.HTML helpers.",
            usage_rules: [:phoenix]
          ]
        ]
      ]
    ]
  end

  defp dialyzer do
    # Share versioned core PLTs locally; preserve the GitHub Actions cache.
    # Prepare a missing shared core cache sequentially across worktrees.
    core_plt_path =
      if System.get_env("GITHUB_ACTIONS") == "true" do
        "_build/plts"
      else
        Mix.Utils.mix_home()
      end

    [
      plt_local_path: "_build/plts",
      plt_core_path: core_plt_path,
      plt_add_apps: [:mix, :ex_unit]
    ]
  end

  # Specifies which paths to compile per environment.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Specifies your project dependencies.
  #
  # Type `mix help deps` for examples and options.
  defp deps do
    [
      {:sentry, "== 14.1.0"},
      {:ash_cloak, "== 0.5.0"},
      {:nimble_totp, "== 1.0.0"},
      {:ash_state_machine, "== 0.3.1"},
      {:oban, "== 2.24.2"},
      {:ash_oban, "== 0.10.3"},
      {:argon2_elixir, "== 4.1.3"},
      {:picosat_elixir, "~> 0.2"},
      {:ash_authentication, "== 5.0.0-rc.22"},
      {:tidewave, "== 0.9.2", only: [:dev]},
      {:ash_postgres, "== 2.16.0"},
      {:ash, "== 3.43.0"},
      {:reactor, "== 1.0.8"},
      {:igniter, "~> 0.9.0", only: [:dev, :test]},
      {:usage_rules, "== 1.3.1", only: [:dev, :test], runtime: false},
      {:credo, "== 1.7.19", only: [:dev, :test], runtime: false},
      {:sobelow, "== 0.19.0", only: [:dev, :test], runtime: false},
      {:dialyxir, "== 1.4.9", only: [:dev, :test], runtime: false},
      {:phoenix, "~> 1.8.17"},
      {:phoenix_ecto, "~> 4.5"},
      {:ecto_sql, "~> 3.15.0"},
      {:postgrex, ">= 0.23.1"},
      {:phoenix_html, "== 4.4.0"},
      {:phoenix_live_reload, "~> 1.2", only: :dev},
      {:phoenix_live_view, "~> 1.2.0"},
      {:lazy_html, ">= 0.1.0", only: :test},
      {:esbuild, "~> 0.10", runtime: Mix.env() == :dev},
      {:tailwind, "~> 0.5", runtime: Mix.env() == :dev},
      {:heroicons,
       github: "tailwindlabs/heroicons",
       tag: "v2.2.0",
       sparse: "optimized",
       app: false,
       compile: false,
       depth: 1},
      {:daisyui,
       github: "saadeghi/daisyui",
       tag: "v5.5.20",
       sparse: "packages/bundle",
       app: false,
       compile: false,
       depth: 1},
      {:telemetry_metrics, "~> 1.0"},
      {:telemetry_poller, "~> 1.0"},
      {:jason, "~> 1.2"},
      {:req, "== 0.7.5"},
      {:dns_cluster, "~> 0.3.0"},
      {:bandit, "~> 1.5"},
      {:ex_dna, "~> 1.5.4", only: [:dev, :test], runtime: false},
      {:vix, "== 0.46.0", only: [:dev, :test]}
    ]
  end

  # Aliases are shortcuts or tasks specific to the current project.
  # For example, to install project dependencies and perform other setup tasks, run:
  #
  #     $ mix setup
  #
  # See the documentation for `Mix` for more info on aliases.
  defp aliases do
    [
      setup: ["deps.get", "ecto.migrate", "assets.setup", "assets.build"],
      "ecto.create": [&reject_campaign_storage!/1, "ecto.create"],
      "ecto.drop": [&reject_campaign_storage!/1, "ecto.drop"],
      "ecto.load": [&reject_campaign_storage!/1, "ecto.load"],
      "ecto.dump": [&reject_campaign_storage!/1, "ecto.dump"],
      "ash.reset": [&reject_campaign_storage!/1, "ash.reset"],
      "ecto.migrate": &run_campaign_migration!("ecto.migrate", &1),
      "ecto.rollback": &run_campaign_migration!("ecto.rollback", &1),
      test: ["ecto.migrate --quiet", "test --warnings-as-errors"],
      "assets.setup": ["tailwind.install --if-missing", "esbuild.install --if-missing"],
      "assets.build": ["compile", "tailwind new_you", "esbuild new_you"],
      "assets.deploy": [
        "tailwind new_you --minify",
        "esbuild new_you --minify",
        "phx.digest"
      ],
      # Fast, blocking, fail-fast gate ordered cheapest and highest-signal first.
      # Historical Foundation Full is never part of this alias.
      check: ["check.static", "test"],
      "check.static": [
        "format --check-formatted",
        "compile --warnings-as-errors",
        "design.check",
        "check.architecture",
        "usage_rules.sync --check",
        "credo --strict",
        "sobelow --exit --skip --private --strict --router lib/new_you_web/router.ex"
      ],
      # Slower engineering gate. Dialyzer owns its PLT build and caching.
      "check.deep": ["dialyzer --format dialyxir"],
      "check.architecture": ["run --no-start tools/architecture/check_ash_writes.exs"]
    ]
  end

  defp reject_campaign_storage!(_args) do
    if campaign_requested?() do
      Mix.raise("Storage lifecycle commands are unavailable in DevCore campaign mode")
    end
  end

  defp run_campaign_migration!(task, args) do
    if campaign_requested?() and Enum.any?(args, &campaign_migration_override?/1) do
      Mix.raise("Alternate migration targets are unavailable in DevCore campaign mode")
    end

    Mix.Task.run(task, args)
  end

  defp campaign_migration_override?(arg) do
    flag = arg |> String.split("=", parts: 2) |> hd()
    flag in ["--repo", "-r", "--migrations-path", "--prefix"]
  end

  defp campaign_requested? do
    Enum.any?(System.get_env(), fn {name, _} ->
      String.starts_with?(name, "DEVCORE_CAMPAIGN_") or
        String.starts_with?(name, "NEWYOU_CAMPAIGN_")
    end)
  end
end
