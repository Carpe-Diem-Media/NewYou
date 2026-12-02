defmodule NewYou.Proof.P815ColdRecordTest do
  # WELL-167 diagnostic only. Removed with the temporary experiment.
  use ExUnit.Case, async: false

  alias NewYou.Proof.P815

  setup do
    path = Path.join(System.tmp_dir!(), "p815-cold-#{System.unique_integer([:positive])}.jsonl")
    previous = System.get_env("P815_COLD_EVIDENCE")
    System.put_env("P815_COLD_EVIDENCE", path)

    on_exit(fn ->
      File.rm(path)

      if previous,
        do: System.put_env("P815_COLD_EVIDENCE", previous),
        else: System.delete_env("P815_COLD_EVIDENCE")
    end)

    %{path: path}
  end

  test "a first-ordinal failure still records the second sample before reraising", %{path: path} do
    failure =
      try do
        raise "unexpected effect"
      rescue
        error -> {error, __STACKTRACE__}
      end

    judged = [
      {%{ordinal: 1, effect: :unexpected}, failure},
      {%{ordinal: 2, effect: :issued}, nil}
    ]

    ExUnit.CaptureIO.capture_io(:stderr, fn ->
      assert_raise RuntimeError, "unexpected effect", fn -> P815.record_samples(judged) end
    end)

    assert path |> File.read!() |> String.split("\n", trim: true) |> Enum.map(&Jason.decode!/1) ==
             [
               %{"kind" => "budget_sample", "ordinal" => 1, "effect" => "unexpected"},
               %{"kind" => "budget_sample", "ordinal" => 2, "effect" => "issued"}
             ]
  end

  test "samples without failures are recorded and returned", %{path: path} do
    judged = [{%{ordinal: 1, effect: :issued}, nil}, {%{ordinal: 2, effect: :issued}, nil}]

    ExUnit.CaptureIO.capture_io(:stderr, fn ->
      assert P815.record_samples(judged) == Enum.map(judged, &elem(&1, 0))
    end)

    assert path |> File.read!() |> String.split("\n", trim: true) |> length() == 2
  end
end
