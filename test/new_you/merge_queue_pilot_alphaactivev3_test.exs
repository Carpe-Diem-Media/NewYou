defmodule NewYou.MergeQueuePilotAlphaActiveV3Test do
  use ExUnit.Case, async: true

  test "isolated native queue active job pilot alpha" do
    assert String.upcase("alpha") == "ALPHA"
  end
end
