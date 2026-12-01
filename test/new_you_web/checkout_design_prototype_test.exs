defmodule NewYouWeb.CheckoutDesignPrototypeTest do
  use ExUnit.Case, async: true
  import Phoenix.LiveViewTest
  @endpoint NewYouWeb.Endpoint

  Code.require_file("../../docs/delivery/design-prototypes/well-198/live/checkout.ex", __DIR__)

  test "validates details, reviews the order and separates payment from rights" do
    {:ok, view, _} =
      live_isolated(Phoenix.ConnTest.build_conn(), NewYouWeb.CheckoutDesignPrototype)

    assert has_element?(view, "h1", "Your cart is empty")
    view |> element("#browse") |> render_click()
    view |> element("#offer-plan") |> render_click()
    assert has_element?(view, "aside", "ZAR 399.00")
    view |> element("#checkout") |> render_click()

    assert view |> form("#details", email: "invalid") |> render_submit() =~
             "Enter the sample email"

    view |> form("#details", email: "alex@example.test", reviewed: "true") |> render_submit()
    assert has_element?(view, "h1", "Review your order")
    view |> element("#handoff") |> render_click()
    view |> element("#exit-missing") |> render_click()
    assert has_element?(view, "h2", "Verifying payment")

    view |> element("#status-paid") |> render_click()
    assert has_element?(view, "h2", "Payment verified. Access pending.")
    refute has_element?(view, "h2", "Purchase confirmed")

    view |> element("#status-confirmed") |> render_click()
    assert has_element?(view, "h2", "Purchase confirmed")
    view |> element("#language") |> render_click()
    assert has_element?(view, "h2", "Aankoop bevestig")
  end

  test "blocks bundle and withdrawn offer checkout" do
    {:ok, view, _} =
      live_isolated(Phoenix.ConnTest.build_conn(), NewYouWeb.CheckoutDesignPrototype)

    view |> element("#browse") |> render_click()
    view |> element("#offer-bundle") |> render_click()
    assert has_element?(view, "p", "The bundle saves")
    refute has_element?(view, "#checkout")

    view |> element("#change-offer") |> render_click()
    view |> element("#offer-assessment") |> render_click()
    view |> element("#withdraw") |> render_click()
    refute has_element?(view, "#checkout")
    view |> element("#remove") |> render_click()
    assert has_element?(view, "h1", "Your cart is empty")
  end
end
