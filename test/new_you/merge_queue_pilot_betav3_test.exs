defmodule NewYou.MergeQueuePilotBetaV3Test do
  use ExUnit.Case, async: true

  test "isolated native queue pilot beta" do
    assert String.upcase("beta") == "BETA"
  end
end
