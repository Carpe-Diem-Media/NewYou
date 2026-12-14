defmodule NewYouWeb.PricingLiveTest do
  use ExUnit.Case, async: false
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  @endpoint NewYouWeb.Endpoint

  test "rejects a sessionless dashboard connection" do
    NewYou.Proof.P805.with_credential_fixture(fn ->
      assert {:error, {:redirect, %{to: "/login/magic"}}} =
               live_isolated(build_conn(), NewYouWeb.PricingLive, session: %{})
    end)
  end

  test "an authorised operator creates, publishes and replaces an offer" do
    NewYou.Proof.P805.with_credential_fixture(fn ->
      session = NewYou.PricingFixtures.operator()

      projected =
        NewYouWeb.PricingTransport.project(%{
          "identity_session_id" => session.session_id,
          "identity_token" => session.token,
          "identity_locale" => "en"
        })

      {:ok, view, _} = live_isolated(build_conn(), NewYouWeb.PricingLive, session: projected)

      attrs = %{
        product: "plan",
        currency: "ZAR",
        amount_minor: "200",
        plan_list_minor: "200",
        assessment_list_minor: "0",
        plan_discount_minor: "0",
        assessment_discount_minor: "0"
      }

      view |> form("#pricing-draft", offer: attrs) |> render_submit()
      assert has_element?(view, "article", "Draft")
      [_, offer_id] = Regex.run(~r/id="offer-([^"]+)"[^>]*>\s*<h3>Plan ·/, render(view))
      view |> element("#offer-#{offer_id} button", "Approve and publish") |> render_click()
      assert has_element?(view, "#decision-title", "Publish this version?")

      view
      |> element("section[aria-labelledby=decision-title] button", "Approve and publish")
      |> render_click()

      assert has_element?(view, "article", "Approved")

      view
      |> form("#pricing-draft", offer: %{attrs | amount_minor: "300", plan_list_minor: "300"})
      |> render_submit()

      [_, offer_id] = Regex.run(~r/id="offer-([^"]+)"[^>]*>\s*<h3>Plan ·/, render(view))
      view |> element("#offer-#{offer_id} button", "Approve and publish") |> render_click()
      assert has_element?(view, "#decision-title", "Publish this version?")

      view
      |> element("section[aria-labelledby=decision-title] button", "Approve and publish")
      |> render_click()

      assert has_element?(view, "article", "Superseded")
      assert has_element?(view, "article", "300")
      assert has_element?(view, "article", "200")
      assert has_element?(view, "article", "English disclosure")
      assert has_element?(view, "article", "Afrikaans disclosure")
    end)
  end

  test "copy matches every approved bilingual operator row" do
    source =
      File.read!(
        "docs/delivery/content-evidence/copy/evidence/FP002_PRICING_OPERATOR_CANDIDATE_v0.1.0.md"
      )

    [_, rows | _] = String.split(source, "```text\n")
    [rows | _] = String.split(rows, "\n```")

    for line <- String.split(rows, "\n", trim: true) do
      [key, _class, _context, en, af] = String.split(line, " | ")
      assert NewYouWeb.PricingOperatorCopy.get(key, "en") == en
      assert NewYouWeb.PricingOperatorCopy.get(key, "af") == af
    end
  end

  test "a revoked read grant prevents subsequent events from exposing history" do
    NewYou.Proof.P805.with_credential_fixture(fn ->
      credentials = NewYou.PricingFixtures.operator()

      session =
        NewYouWeb.PricingTransport.project(%{
          "identity_session_id" => credentials.session_id,
          "identity_token" => credentials.token,
          "identity_locale" => "en"
        })

      {:ok, view, _} = live_isolated(build_conn(), NewYouWeb.PricingLive, session: session)

      {:ok, %{actor_id: actor, grant_id: grant_id}} =
        NewYou.Identity.Pricing.authorize(credentials, :read)

      grant = Ash.get!(NewYou.Identity.IdentityGrant, grant_id, authorize?: false)

      {:ok, _} =
        Ash.update(grant, %{actor_id: actor, reason_code: :security_review},
          action: :revoke,
          authorize?: false
        )

      assert {:error, {:redirect, %{to: "/login/magic"}}} = render_hook(view, "cancel", %{})
    end)
  end

  test "renders the approved Afrikaans decision copy" do
    NewYou.Proof.P805.with_credential_fixture(fn ->
      credentials = NewYou.PricingFixtures.operator()

      session =
        NewYouWeb.PricingTransport.project(%{
          "identity_session_id" => credentials.session_id,
          "identity_token" => credentials.token,
          "identity_locale" => "af"
        })

      {:ok, view, _} = live_isolated(build_conn(), NewYouWeb.PricingLive, session: session)
      assert has_element?(view, "#desk[lang=af]", "Pryse en aanbiedinge")

      attrs = %{
        product: "plan",
        currency: "ZAR",
        amount_minor: "200",
        plan_list_minor: "200",
        assessment_list_minor: "0",
        plan_discount_minor: "0",
        assessment_discount_minor: "0"
      }

      view |> form("#pricing-draft", offer: attrs) |> render_submit()
      [_, id] = Regex.run(~r/id="offer-([^"]+)"[^>]*>\s*<h3>Plan ·/, render(view))
      view |> element("#offer-#{id} button", "Keur goed en publiseer") |> render_click()
      assert has_element?(view, "#decision-title", "Publiseer hierdie weergawe?")
      assert has_element?(view, "section", "Sodra jy hierdie weergawe goedkeur")
    end)
  end
end
