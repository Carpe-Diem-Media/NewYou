defmodule NewYouWeb.CheckoutCopyTest do
  use ExUnit.Case, async: true

  alias NewYouWeb.CheckoutCopy

  test "renders approved locale and exact tokens" do
    assert {:ok, "Gaan jou bestelling na"} =
             CheckoutCopy.fetch("commerce.checkout.review.title", "af")

    assert {:ok, "Total: ZAR 549,00"} =
             CheckoutCopy.fetch("commerce.checkout.review.total", "en", %{
               "active_price" => "ZAR 549,00"
             })

    assert {:ok, "Digital Temperament Assessment"} =
             CheckoutCopy.fetch("commerce.product.assessment.title", "en")
  end

  test "rejects ineligible keys, missing locales and unmatched tokens" do
    for key <-
          ~w(shared.action.back shared.action.continue shared.action.retry shared.action.contact_support) do
      assert :error = CheckoutCopy.fetch(key, "en")
    end

    assert :error = CheckoutCopy.fetch("commerce.checkout.review.title", "fr")
    assert :error = CheckoutCopy.fetch("commerce.checkout.review.total", "en")
  end

  test "variable offer copy requires exact locale approval and keeps accepted terms" do
    offer = %{
      offer_id: Ecto.UUID.generate(),
      product: :plan,
      price_version: "pricing-v1",
      currency: "ZAR",
      amount_minor: 41000,
      list_minor: 41000,
      discount_minor: 0,
      promotion_version: nil,
      allocation_version: nil,
      components: %{plan: %{list_minor: 41000, discount_minor: 0, amount_minor: 41000}}
    }

    assert {:ok, approvals} = NewYou.Commerce.PricingDisclosure.approvals(offer)
    active = Map.merge(offer, approvals)
    assert CheckoutCopy.eligible_offer?(active)
    assert CheckoutCopy.eligible_disclosure?(active, "en")
    assert CheckoutCopy.eligible_disclosure?(active, "af")

    refute CheckoutCopy.eligible_disclosure?(
             %{active | disclosure_af_id: Ecto.UUID.generate()},
             "af"
           )

    accepted = Map.merge(offer, %{language: :en, disclosure_id: approvals.disclosure_en_id})
    assert CheckoutCopy.eligible_accepted?(accepted, "af")
    refute CheckoutCopy.eligible_accepted?(%{accepted | amount_minor: 42000}, "en")
    refute CheckoutCopy.eligible_disclosure?(accepted, "af")
  end
end
