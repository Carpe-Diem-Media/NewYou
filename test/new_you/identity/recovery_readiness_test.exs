defmodule NewYou.Identity.RecoveryReadinessTest do
  use ExUnit.Case, async: false

  alias NewYou.Identity.RecoveryReadiness

  test "application start leaves every declared Recovery module loaded" do
    modules = RecoveryReadiness.modules()

    assert NewYou.Identity.Recovery in modules
    assert Enum.reject(modules, &:erlang.module_loaded/1) == []
  end

  test "the declared modules are unique, compiled and free of load hooks and test seams" do
    modules = RecoveryReadiness.modules()

    assert modules == Enum.uniq(modules)

    for module <- modules do
      refute String.starts_with?(Atom.to_string(module), "Elixir.NewYou.Proof."),
             "#{inspect(module)} is TEST instrumentation"

      path = :code.which(module)
      assert is_list(path), "#{inspect(module)} has no BEAM file"

      # Reads the BEAM file without running it. Elixir and Erlang modules both
      # record an on_load hook as an abstract-code attribute.
      assert {:ok, {^module, [abstract_code: {:raw_abstract_v1, forms}]}} =
               :beam_lib.chunks(path, [:abstract_code])

      refute Enum.any?(forms, &match?({:attribute, _, :on_load, _}, &1)),
             "#{inspect(module)} declares an on_load hook"
    end
  end

  test "a module that cannot load fails readiness with a bounded diagnostic" do
    missing = for n <- 1..7, do: Module.concat(NewYou.RecoveryReadinessTest.Missing, "M#{n}")

    assert {:error, {:recovery_readiness, 7, sample}} =
             RecoveryReadiness.load([Enumerable | missing])

    assert length(sample) == 5
    assert Enum.all?(sample, fn {module, reason} -> module in missing and reason == :nofile end)
  end

  test "readiness issues no database query" do
    parent = self()
    handler = "recovery-readiness-#{System.unique_integer([:positive])}"

    :ok =
      :telemetry.attach(
        handler,
        [:new_you, :repo, :query],
        fn _event, _measurements, _metadata, _config -> send(parent, :query) end,
        nil
      )

    try do
      assert RecoveryReadiness.prepare() == :ok
      refute_received :query
    after
      :telemetry.detach(handler)
    end
  end
end
