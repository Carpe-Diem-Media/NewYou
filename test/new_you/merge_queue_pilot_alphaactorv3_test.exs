defmodule NewYou.MergeQueuePilotAlphaActorV3Test do
  use ExUnit.Case, async: true

  test "isolated native queue actor pilot alpha" do
    assert String.upcase("alpha") == "ALPHA"
  end
end
