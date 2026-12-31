defmodule NewYou.MergeQueuePilotAlphaDiagnosticV4Test do
  use ExUnit.Case, async: true

  test "isolated alpha diagnostic v4 synthetic queue member" do
    assert String.upcase("alpha") == "ALPHA"
  end
end
