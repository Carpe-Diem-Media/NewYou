if Mix.env() == :test do
  defmodule NewYouWeb.CheckoutController do
    @moduledoc false
    use NewYouWeb, :controller

    alias NewYou.Commerce.{HostedCheckout, OfferAdmission}
    alias NewYou.Identity.SyntheticPurchaseParties
    alias NewYouWeb.{CheckoutCopy, CheckoutStatusHTML}

    @products %{"assessment" => :assessment, "plan" => :plan, "bundle" => :bundle}
    @languages %{"en" => :en, "af" => :af}
    @scope %{provider: :paystack, integration: :local_fixture, environment: :test, channel: :card}
    @salt "checkout review"

    plug :private_page

    def offers(conn, %{"locale" => locale}) when is_map_key(@languages, locale) do
      credentials = credentials(conn)

      if match?({:ok, _}, NewYou.Identity.authorize_canonical_session(credentials)) do
        render_offers(conn, credentials, locale)
      else
        unavailable(conn)
      end
    end

    def offers(conn, _), do: unavailable(conn)

    defp render_offers(conn, credentials, locale) do
      results =
        Map.new(@products, fn {key, product} ->
          {key, OfferAdmission.fixture_offer(credentials, product)}
        end)

      offers =
        for key <- ["bundle", "plan", "assessment"],
            {:ok, terms} <- [results[key]],
            CheckoutCopy.eligible_offer?(terms),
            CheckoutCopy.eligible_disclosure?(terms, locale) do
          %{
            label: text!("commerce.product.#{key}.title", locale),
            amount: CheckoutCopy.amount(terms.amount_minor, locale),
            product: key,
            saving:
              key == "bundle" &&
                text!("commerce.product.catalogue.price.saving", locale, %{
                  "bundle_saving" => CheckoutCopy.amount(terms.discount_minor, locale)
                })
          }
        end

      credit_denied? =
        Enum.any?(results, fn {_, result} -> result == {:error, :unused_credit} end)

      alternative? = credit_denied? and Enum.any?(offers, &(&1.product == "plan"))

      render(conn, :offers,
        locale: locale,
        offers: offers,
        operation: Ecto.UUID.generate(),
        language_path: if(locale == "en", do: "/checkout/af", else: "/checkout/en"),
        other_language: if(locale == "en", do: "af", else: "en"),
        unavailable: text!("commerce.checkout.review.unavailable", locale),
        credit_heading:
          credit_denied? &&
            text!("commerce.product.eligibility.already_have_credit.title", locale),
        credit_body:
          alternative? && text!("commerce.product.eligibility.already_have_credit.body", locale),
        alternative_action: alternative? && text!("commerce.product.plan.action.review", locale)
      )
    end

    def review(conn, %{"locale" => locale, "product" => key, "operation" => operation})
        when is_map_key(@languages, locale) and is_map_key(@products, key) do
      credentials = credentials(conn)
      product = @products[key]

      with {:ok, active} <- OfferAdmission.fixture_offer(credentials, product),
           true <- CheckoutCopy.eligible_offer?(active),
           true <- CheckoutCopy.eligible_disclosure?(active, locale),
           {:ok, authority} <- SyntheticPurchaseParties.self_purchase(credentials, operation),
           {:ok, quote} <-
             OfferAdmission.quote(authority, %{product: product, language: @languages[locale]}),
           true <- quote.offer_id == active.offer_id,
           true <- CheckoutCopy.eligible_offer?(quote),
           true <- CheckoutCopy.eligible_disclosure?(quote, locale),
           {:ok, %{account_id: account}} <-
             NewYou.Identity.authorize_canonical_session(credentials) do
        token =
          Phoenix.Token.sign(
            conn,
            @salt,
            {account, locale,
             Map.take(quote, [:operation_id, :quote_id, :disclosure_fingerprint])}
          )

        label = if locale == "en", do: "You", else: "Jy"

        render(conn, :review,
          locale: locale,
          payer: text!("commerce.checkout.review.payer", locale, %{"payer_label" => label}),
          recipient:
            text!("commerce.checkout.review.recipient", locale, %{"recipient_label" => label}),
          token: token,
          heading: text!("commerce.checkout.review.title", locale),
          product: text!("commerce.product.#{key}.title", locale),
          total:
            text!("commerce.checkout.review.total", locale, %{
              "active_price" => CheckoutCopy.amount(quote.amount_minor, locale)
            }),
          allocation: allocation(quote, locale),
          accept: text!("commerce.checkout.accept.action", locale)
        )
      else
        _ -> unavailable(conn)
      end
    end

    def review(conn, _), do: unavailable(conn)

    def accept(conn, %{"locale" => locale, "review" => token})
        when is_map_key(@languages, locale) do
      credentials = credentials(conn)

      with {:ok, {account, ^locale, review}} <-
             Phoenix.Token.verify(conn, @salt, token, max_age: 900),
           {:ok, %{account_id: ^account}} <-
             NewYou.Identity.authorize_canonical_session(credentials),
           {:ok, authority} <-
             SyntheticPurchaseParties.self_purchase(credentials, review.operation_id),
           {:ok, accepted} <- OfferAdmission.accept(authority, review) do
        redirect(conn, to: "/checkout/#{locale}/status/#{accepted.purchase_id}")
      else
        {:error, :stale_quote} -> stale_review(conn, locale)
        _ -> unavailable(conn)
      end
    end

    def accept(conn, _), do: unavailable(conn)

    def handoff(conn, %{"locale" => locale, "id" => id}) when is_map_key(@languages, locale) do
      credentials = credentials(conn)

      with {:ok, ^id} <- Ecto.UUID.cast(id),
           {:ok, snapshot} <- OfferAdmission.fixture_checkout_snapshot(credentials, id),
           true <- CheckoutCopy.eligible_accepted?(snapshot.terms, locale),
           {:ok, %{status: :retained, authorization_url: url}} <-
             recover_or_start(credentials, snapshot) do
        conn |> put_resp_header("location", url) |> send_resp(303, "")
      else
        _ ->
          case Ecto.UUID.cast(id) do
            {:ok, ^id} -> redirect(conn, to: "/checkout/#{locale}/status/#{id}")
            _ -> unavailable(conn)
          end
      end
    end

    def handoff(conn, _), do: unavailable(conn)

    defp stale_review(conn, locale) do
      conn
      |> put_status(:conflict)
      |> render(:show,
        heading: text!("commerce.checkout.review.changed", locale),
        messages: [],
        receipt_amount: nil,
        handoff: nil,
        refresh: nil
      )
    end

    defp recover_or_start(credentials, snapshot) do
      case HostedCheckout.recover(credentials, snapshot, @scope) do
        {:ok, %{status: :retained}} = retained -> retained
        {:ok, %{status: :ambiguous}} = unresolved -> unresolved
        _ -> start_checkout(credentials, snapshot)
      end
    end

    defp start_checkout(credentials, snapshot) do
      with {:ok, listener} <- Application.fetch_env(:new_you, :s2_checkout_fixture_listener),
           {:ok, _} <- HostedCheckout.prepare(credentials, snapshot, @scope) do
        HostedCheckout.initialize(credentials, snapshot, @scope, listener)
      end
    end

    defp allocation(%{product: :bundle} = quote, locale) do
      [
        text!("commerce.product.bundle.allocation.title", locale),
        text!("commerce.product.bundle.allocation.intro", locale),
        text!("commerce.product.bundle.allocation.assessment", locale, %{
          "assessment_component_amount" =>
            CheckoutCopy.amount(quote.components.assessment.amount_minor, locale)
        }),
        text!("commerce.product.bundle.allocation.plan", locale, %{
          "plan_component_amount" =>
            CheckoutCopy.amount(quote.components.plan.amount_minor, locale)
        }),
        text!("commerce.product.catalogue.price.saving", locale, %{
          "bundle_saving" => CheckoutCopy.amount(quote.discount_minor, locale)
        })
      ]
    end

    defp allocation(_, _), do: []

    defp text!(key, locale, tokens \\ %{}) do
      {:ok, value} = CheckoutCopy.fetch(key, locale, tokens)
      value
    end

    defp credentials(conn),
      do: %{
        session_id: get_session(conn, :identity_session_id),
        token: get_session(conn, :identity_token)
      }

    defp private_page(conn, _) do
      conn
      |> put_resp_header("cache-control", "no-store")
      |> put_resp_header("referrer-policy", "no-referrer")
      |> assign(:page_language, conn.params["locale"])
      |> put_view(html: CheckoutStatusHTML)
    end

    defp unavailable(conn), do: send_resp(conn, 404, "")
  end
end
