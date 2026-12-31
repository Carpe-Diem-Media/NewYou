defmodule NewYou.MergeQueuePilotAlphaTest do
  use ExUnit.Case, async: true

  test "isolated alpha pilot identity executes" do
    assert String.upcase("pilot-alpha") == "PILOT-ALPHA"
  end
end
