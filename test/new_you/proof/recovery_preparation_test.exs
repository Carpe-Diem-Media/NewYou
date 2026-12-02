defmodule NewYou.Proof.RecoveryPreparationTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureIO

  alias NewYou.Proof.RecoveryPreparation

  # The treatment arm is never run here. Loading modules in this BEAM would
  # prewarm the test VM, which the WELL-167 authorization forbids.

  test "no arm prints nothing and changes nothing" do
    assert capture_io(fn -> assert RecoveryPreparation.prepare(nil) == :ok end) == ""
  end

  test "the control arm reports startup without loading modules" do
    line = capture_io(fn -> assert RecoveryPreparation.prepare("control") == :ok end)

    assert [
             %{
               arm: :control,
               startup_us: startup,
               preload_us: 0,
               declared: 0,
               added: 0,
               failures: 0
             }
           ] =
             line |> String.trim_trailing() |> RecoveryPreparation.parse()

    assert startup > 0
  end

  test "an unknown arm fails closed" do
    assert_raise KeyError, fn -> RecoveryPreparation.prepare("warm") end
  end

  test "parses only the fixed treatment line" do
    assert RecoveryPreparation.parse("P815_PREPARE treatment 2100000 771069 2939 2682 0") == [
             %{
               arm: :treatment,
               startup_us: 2_100_000,
               preload_us: 771_069,
               declared: 2939,
               added: 2682,
               failures: 0
             }
           ]

    for line <- [
          "P815_PREPARE warm 1 0 0 0 0",
          "P815_PREPARE treatment 1 2 3 4",
          "P815_PREPARE treatment 1 2 3 4 5 6",
          "P815_PREPARE treatment -1 2 3 4 5",
          "P815_PREPARE treatment 12345678901 2 3 4 5",
          " P815_PREPARE control 1 0 0 0 0",
          "P815_PREPARE control 1 0 0 0 0 secret"
        ] do
      assert RecoveryPreparation.parse(line) == [], line
    end
  end

  test "the bounded treatment set excludes NIF and tooling applications" do
    refute Enum.any?(
             RecoveryPreparation.apps(),
             &(&1 in [:argon2_elixir, :bcrypt_elixir, :lazy_html, :picosat_elixir, :hex, :mix])
           )
  end
end
