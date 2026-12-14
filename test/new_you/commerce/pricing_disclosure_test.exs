defmodule NewYou.Commerce.PricingDisclosureTest do
  use ExUnit.Case, async: true

  alias NewYou.Commerce.PricingDisclosure

  test "locale approvals bind the complete immutable offer terms" do
    offer = %{
      offer_id: Ecto.UUID.generate(),
      product: :bundle,
      price_version: "pricing-v1",
      currency: "ZAR",
      amount_minor: 55000,
      list_minor: 65000,
      discount_minor: 10000,
      promotion_version: "promo-1",
      allocation_version: "allocation-1",
      components: %{
        assessment: %{list_minor: 25000, discount_minor: 5000, amount_minor: 20000},
        plan: %{list_minor: 40000, discount_minor: 5000, amount_minor: 35000}
      }
    }

    assert {:ok, approvals} = PricingDisclosure.approvals(offer)
    assert approvals.disclosure_en_id != approvals.disclosure_af_id
    assert {:ok, ^approvals} = PricingDisclosure.approvals(offer)
    assert {:ok, changed} = PricingDisclosure.approvals(%{offer | price_version: "pricing-v2"})
    assert changed.disclosure_en_id != approvals.disclosure_en_id
    assert {:error, _} = PricingDisclosure.approvals(%{offer | amount_minor: 55001})
  end
end
