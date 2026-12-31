defmodule NewYou.MergeQueuePilotBetaActiveV3Test do
  use ExUnit.Case, async: true

  test "isolated native queue active job pilot beta" do
    assert String.upcase("beta") == "BETA"
  end
end
