defmodule NewYou.Proof.RecoveryPreparationTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureIO

  alias NewYou.Proof.RecoveryPreparation
  alias NewYou.Proof.RecoveryPreparation.Invalid

  # The treatment arm is never run here. Loading modules in this BEAM would
  # prewarm the test VM, which the WELL-167 authorization forbids. The guard
  # reads BEAM files without loading them.

  test "no arm prints nothing and changes nothing" do
    assert capture_io(fn -> assert RecoveryPreparation.prepare(nil) == :ok end) == ""
  end

  test "the control arm reports startup without loading modules" do
    line = capture_io(fn -> assert RecoveryPreparation.prepare("control") == :ok end)

    assert [
             %{
               arm: :control,
               startup_us: startup,
               guard_us: 0,
               preload_us: 0,
               declared: 0,
               added: 0,
               failures: 0
             }
           ] = line |> String.trim_trailing() |> RecoveryPreparation.parse()

    assert startup > 0
  end

  test "an unknown arm fails closed" do
    assert_raise KeyError, fn -> RecoveryPreparation.prepare("warm") end
  end

  test "parses only the fixed preparation lines" do
    assert RecoveryPreparation.parse("P815_PREPARE treatment 2100000 2011661 771069 2939 2682 0") ==
             [
               %{
                 arm: :treatment,
                 startup_us: 2_100_000,
                 guard_us: 2_011_661,
                 preload_us: 771_069,
                 declared: 2939,
                 added: 2682,
                 failures: 0
               }
             ]

    assert RecoveryPreparation.parse("P815_PREPARE_INVALID on_load") == [%{invalid: :on_load}]

    for line <- [
          "P815_PREPARE warm 1 0 0 0 0 0",
          "P815_PREPARE treatment 1 2 3 4 5",
          "P815_PREPARE treatment 1 2 3 4 5 6 7",
          "P815_PREPARE treatment -1 2 3 4 5 6",
          "P815_PREPARE treatment 12345678901 2 3 4 5 6",
          " P815_PREPARE control 1 0 0 0 0 0",
          "P815_PREPARE control 1 0 0 0 0 0 secret",
          "P815_PREPARE_INVALID anything",
          "P815_PREPARE_INVALID on_load secret"
        ] do
      assert RecoveryPreparation.parse(line) == [], line
    end
  end

  test "the guard rejects an application that is not loaded" do
    assert %Invalid{category: :missing_application} =
             catch_error(RecoveryPreparation.guard!([:well_167_absent_application]))
  end

  test "the guard rejects a declared module with an on_load hook before loading it" do
    assert %Invalid{category: :on_load} =
             catch_error(RecoveryPreparation.guard!([:bcrypt_elixir]))
  end

  test "the guard verifies modules without loading them" do
    modules = RecoveryPreparation.guard!([:joken])
    before = Enum.map(modules, &:code.is_loaded/1)

    assert modules != []
    assert Enum.map(RecoveryPreparation.guard!([:joken]), &:code.is_loaded/1) == before
  end

  test "the bounded treatment set excludes NIF and tooling applications" do
    refute Enum.any?(
             RecoveryPreparation.apps(),
             &(&1 in [:argon2_elixir, :bcrypt_elixir, :lazy_html, :picosat_elixir, :hex, :mix])
           )
  end
end
