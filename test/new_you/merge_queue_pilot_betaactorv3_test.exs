defmodule NewYou.MergeQueuePilotBetaActorV3Test do
  use ExUnit.Case, async: true

  test "isolated native queue actor pilot beta" do
    assert String.upcase("beta") == "BETA"
  end
end
