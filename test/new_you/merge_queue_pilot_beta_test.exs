defmodule NewYou.MergeQueuePilotBetaTest do
  use ExUnit.Case, async: true

  test "isolated beta pilot identity executes" do
    assert String.upcase("pilot-beta") == "PILOT-BETA"
  end
end
