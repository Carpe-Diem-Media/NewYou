defmodule NewYou.Commerce.PaystackDisputeCaseTest do
  use ExUnit.Case, async: true

  alias NewYou.Commerce.PaystackDisputeCase

  test "only known open observations without a resolution establish a contest" do
    for status <- ["awaiting-merchant-feedback", "awaiting-bank-feedback", "pending"] do
      assert PaystackDisputeCase.classify(status, nil) == :unresolved
      assert PaystackDisputeCase.classify(status, nil, 4_500, 4_500, "ZAR", "ZAR") == :contested
      assert PaystackDisputeCase.classify(status, "merchant-won") == :unresolved
    end
  end

  test "terminal looking, partial and currency-mismatched provider fields do not establish an outcome" do
    for status <- ["resolved", "archived", "new-provider-status"] do
      for resolution <- [nil, "merchant-won", "unknown-resolution"] do
        assert PaystackDisputeCase.classify(status, resolution) == :unresolved
      end
    end

    assert PaystackDisputeCase.classify(
             "resolved",
             "merchant-accepted",
             4_500,
             4_500,
             "ZAR",
             "ZAR"
           ) ==
             :unresolved

    assert PaystackDisputeCase.classify(
             "resolved",
             "merchant-accepted",
             2_000,
             4_500,
             "ZAR",
             "ZAR"
           ) ==
             :unresolved

    assert PaystackDisputeCase.classify("resolved", "declined", nil, 4_500, nil, "ZAR") ==
             :unresolved

    assert PaystackDisputeCase.classify("pending", nil, nil, 4_500, "USD", "ZAR") ==
             :unresolved

    assert PaystackDisputeCase.classify("pending", nil, 2_000, 4_500, "ZAR", "ZAR") ==
             :unresolved

    assert PaystackDisputeCase.classify("pending", nil, 4_500, 4_500, nil, "ZAR") ==
             :unresolved
  end
end
