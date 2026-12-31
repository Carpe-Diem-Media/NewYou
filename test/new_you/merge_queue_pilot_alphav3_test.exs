defmodule NewYou.MergeQueuePilotAlphaV3Test do
  use ExUnit.Case, async: true

  test "isolated native queue pilot alpha" do
    assert String.upcase("alpha") == "ALPHA"
  end
end
