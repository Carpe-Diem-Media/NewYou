if Mix.env() == :test do
  defmodule NewYouWeb.CheckoutStatusController do
    @moduledoc false
    use NewYouWeb, :controller

    alias NewYou.{Commerce, Entitlements, Identity}
    alias NewYou.Commerce.{HostedCheckout, OfferAdmission}
    alias NewYouWeb.CheckoutCopy

    @scope %{provider: :paystack, integration: :local_fixture, environment: :test, channel: :card}

    def show(conn, %{"locale" => locale, "id" => id}) when locale in ["en", "af"] do
      credentials = %{
        session_id: get_session(conn, :identity_session_id),
        token: get_session(conn, :identity_token)
      }

      conn =
        conn
        |> put_resp_header("cache-control", "no-store")
        |> put_resp_header("referrer-policy", "no-referrer")
        |> assign(:page_language, locale)
        |> put_view(html: NewYouWeb.CheckoutStatusHTML)

      case Identity.authorize_canonical_session(credentials) do
        {:ok, _} -> render_status(conn, credentials, id, locale)
        _ -> render_keys(conn, locale, :unauthorized, ["commerce.checkout.session.required"])
      end
    end

    def show(conn, _),
      do: conn |> put_resp_header("cache-control", "no-store") |> send_resp(404, "")

    defp render_status(conn, credentials, id, locale) do
      payment = Commerce.fixture_purchase_payment_status(credentials, id)
      rights = Entitlements.fixture_purchase_access(credentials, id)

      conn =
        conn
        |> assign(:handoff, handoff(payment, credentials, id, locale))
        |> assign(:receipt_amount, receipt_amount(payment, credentials, id, locale))

      payment = payment_after_access(payment, rights)

      case Enum.uniq(payment_keys(payment) ++ access_keys(rights)) do
        [] ->
          render_keys(conn, locale, :not_found, ["commerce.checkout.status.unavailable"])

        keys ->
          other = if locale == "en", do: "af", else: "en"

          conn
          |> assign(:language_path, "/checkout/#{other}/status/#{id}")
          |> assign(:other_language, other)
          |> render_keys(locale, :ok, keys ++ ["commerce.checkout.status.refresh"])
      end
    end

    defp receipt_amount({:ok, state}, credentials, id, locale)
         when state in [:verified, :verified_grant_pending] do
      with {:ok, snapshot} <- OfferAdmission.snapshot(credentials, id),
           true <- CheckoutCopy.eligible_offer?(snapshot.terms),
           true <-
             CheckoutCopy.eligible_disclosure?(
               snapshot.terms,
               Atom.to_string(snapshot.terms.language)
             ),
           {:ok, text} <-
             CheckoutCopy.fetch("commerce.payment.receipt.amount", locale, %{
               "active_price" => CheckoutCopy.amount(snapshot.terms.amount_minor, locale)
             }) do
        text
      else
        _ -> nil
      end
    end

    defp receipt_amount(_, _, _, _), do: nil

    defp handoff({:ok, state}, _credentials, id, locale) when state in [:accepted, :prepared] do
      if Application.get_env(:new_you, :s2_checkout_fixture_listener) do
        handoff_copy(id, locale, "commerce.checkout.redirect.action")
      end
    end

    defp handoff({:ok, :unresolved}, credentials, id, locale) do
      with {:ok, snapshot} <- OfferAdmission.snapshot(credentials, id),
           true <- CheckoutCopy.eligible_offer?(snapshot.terms),
           {:ok, %{status: :retained}} <- HostedCheckout.recover(credentials, snapshot, @scope) do
        handoff_copy(id, locale, "commerce.checkout.redirect.resume")
      else
        _ -> nil
      end
    end

    defp handoff(_, _, _, _), do: nil

    defp handoff_copy(id, locale, key) do
      with {:ok, body} <- CheckoutCopy.fetch("commerce.checkout.redirect.body", locale),
           {:ok, action} <- CheckoutCopy.fetch(key, locale) do
        %{body: body, action: action, path: "/checkout/#{locale}/status/#{id}/handoff"}
      else
        _ -> nil
      end
    end

    defp render_keys(conn, locale, status, [heading_key | keys]) do
      with {:ok, heading} <- CheckoutCopy.fetch(heading_key, locale),
           {:ok, messages} <- status_messages(keys, locale),
           {:ok, refresh} <- refresh_label(keys, locale) do
        conn
        |> put_status(status)
        |> assign(:page_title, heading)
        |> render(:show,
          heading: heading,
          handoff: conn.assigns[:handoff],
          receipt_amount: conn.assigns[:receipt_amount],
          messages: messages,
          refresh: refresh
        )
      else
        _ -> send_resp(conn, 404, "")
      end
    end

    defp status_messages(keys, locale) do
      messages =
        keys
        |> List.delete("commerce.checkout.status.refresh")
        |> Enum.map(&CheckoutCopy.fetch(&1, locale))

      if Enum.all?(messages, &match?({:ok, _}, &1)) do
        {:ok, Enum.map(messages, &elem(&1, 1))}
      else
        :error
      end
    end

    defp refresh_label(keys, locale) do
      if "commerce.checkout.status.refresh" in keys,
        do: CheckoutCopy.fetch("commerce.checkout.status.refresh", locale),
        else: {:ok, nil}
    end

    defp payment_after_access({:ok, :verified_grant_pending}, {:ok, %{outstanding?: false}}),
      do: {:ok, :verified}

    defp payment_after_access(payment, _rights), do: payment

    defp payment_keys({:ok, state}) when state in [:accepted, :prepared],
      do: ["commerce.checkout.accept.saved"]

    defp payment_keys({:ok, :unresolved}),
      do: ["commerce.payment.pending.title", "commerce.payment.pending.do_not_pay_again"]

    defp payment_keys({:ok, reason})
         when reason in [
                :initialize_unresolved,
                :payment_failed,
                :insufficient_funds,
                :checkout_abandoned
              ],
         do: [
           "commerce.payment.pending.title",
           "commerce.payment.reason.#{reason}",
           "commerce.payment.pending.do_not_pay_again"
         ]

    defp payment_keys({:ok, :verification_unavailable}),
      do: [
        "commerce.payment.pending.title",
        "commerce.checkout.status.degraded",
        "commerce.payment.pending.do_not_pay_again"
      ]

    defp payment_keys({:ok, :verifying}),
      do: ["commerce.payment.verifying", "commerce.payment.pending.do_not_pay_again"]

    defp payment_keys({:ok, :verified_grant_pending}),
      do: ["commerce.payment.reason.verified", "commerce.payment.receipt.grant_pending"]

    defp payment_keys({:ok, :verified}), do: ["commerce.payment.reason.verified"]
    defp payment_keys(_), do: []

    defp access_keys({:ok, %{rights: rights, outstanding?: outstanding?}}) do
      pending = if outstanding?, do: ["commerce.payment.receipt.grant_pending"], else: []
      pending ++ right_keys(rights)
    end

    defp access_keys(_), do: []

    defp right_keys(rights) do
      for {component, state} <- Enum.sort(rights) do
        suffix =
          case state do
            :available_unused -> "available"
            :held_unconsumed -> "held"
            :ended -> "lost"
            :suspended -> "suspended"
            :restored -> "restored"
          end

        "commerce.entitlement.#{component}.#{suffix}"
      end
    end
  end
end
