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
end
