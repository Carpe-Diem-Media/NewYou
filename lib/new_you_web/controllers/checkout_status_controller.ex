if Mix.env() == :test do
  defmodule NewYouWeb.CheckoutStatusController do
    @moduledoc false
    use NewYouWeb, :controller

    alias NewYou.{Commerce, Entitlements, Identity}
    alias NewYou.Commerce.{HostedCheckout, OfferAdmission}
    alias NewYouWeb.CheckoutCopy

    @scope %{provider: :paystack, integration: :local_fixture, environment: :test, channel: :card}
    # TEST seams: a one-shot action between the access and refund reads, and
    # presentation lines that replace the Commerce refund result.
    @observation_gap {__MODULE__, :between_observation_reads}
    @presentation_lines {__MODULE__, :presentation_lines}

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
      with {:ok, snapshot} <- OfferAdmission.fixture_checkout_snapshot(credentials, id),
           true <- CheckoutCopy.eligible_accepted?(snapshot.terms, locale) do
        render_eligible_status(conn, credentials, snapshot, locale)
      else
        _ -> send_resp(conn, 404, "")
      end
    end

    defp render_eligible_status(conn, credentials, %{purchase_id: id} = snapshot, locale) do
      payment = Commerce.fixture_purchase_payment_status(credentials, id)

      # A copy failure or a denied recheck never falls back to an earlier page.
      case observe(payment, credentials, snapshot, locale) do
        {:ok, refunds, rights} ->
          conn =
            conn
            |> assign(:handoff, handoff(payment, credentials, snapshot, locale))
            |> assign(:receipt_amount, receipt_amount(payment, snapshot.terms, locale))

          payment = payment_after_access(payment, rights)
          keys = Enum.uniq(payment_keys(payment) ++ access_keys(rights))
          render_status_keys(conn, {id, refunds}, locale, keys)

        {:error, :session_denied} ->
          render_keys(conn, locale, :unauthorized, ["commerce.checkout.session.required"])

        :error ->
          send_resp(conn, 404, "")
      end
    end

    defp render_status_keys(conn, _status, locale, []),
      do: render_keys(conn, locale, :not_found, ["commerce.checkout.status.unavailable"])

    defp render_status_keys(conn, {id, refunds}, locale, keys) do
      other = if locale == "en", do: "af", else: "en"

      conn
      |> assign(:refunds, refunds)
      |> assign(:language_path, "/checkout/#{other}/status/#{id}")
      |> assign(:other_language, other)
      |> render_keys(locale, :ok, keys ++ ["commerce.checkout.status.refresh"])
    end

    # Payer refund facts sit between two reads of the access projection. A change
    # in access across that gap means a settlement interleaved, so the section
    # degrades to the unavailable line rather than pairing refund wording with
    # the earlier access.
    defp observe(payment, credentials, %{purchase_id: id} = snapshot, locale) do
      if refund_history?(payment, snapshot),
        do: observe_refunds(credentials, id, locale),
        else: {:ok, nil, Entitlements.fixture_purchase_access(credentials, id)}
    end

    # Payer refund history covers bundle self-purchases only.
    defp refund_history?({:ok, state}, %{terms: %{product: :bundle}})
         when state in [:verified, :verified_grant_pending],
         do: true

    defp refund_history?(_, _), do: false

    defp observe_refunds(credentials, id, locale) do
      before = Entitlements.fixture_purchase_access(credentials, id)
      between_observation_reads()
      refunds = payer_refund_history(credentials, id)
      rights = Entitlements.fixture_purchase_access(credentials, id)

      # The owner reports a lapsed session or a suppressed party as not disclosed,
      # the same as a recipient or gift party, and a lapse or suppression after the
      # refund read is seen by neither projection. Re-read the protected snapshot
      # once after the whole observation: it authenticates the session and applies
      # current party Privacy, so no earlier receipt, refund facts or rights are
      # shown to a lapsed or suppressed party. A withdrawn commercial purpose is not
      # a party Privacy denial and is not checked here.
      case OfferAdmission.fixture_checkout_snapshot(credentials, id) do
        {:ok, _snapshot} -> observed_refunds(refunds, before, rights, locale)
        _ -> post_observation_denial(credentials)
      end
    end

    defp post_observation_denial(credentials) do
      if session_current?(credentials), do: :error, else: {:error, :session_denied}
    end

    defp observed_refunds(refunds, before, rights, locale) do
      case refunds do
        {:error, reason}
        when reason in [:refund_history_not_disclosed, :refund_history_unproven] ->
          {:ok, nil, rights}

        {:error, :refund_history_unavailable} ->
          observed(refund_section(locale, ["commerce.refund.history.unavailable"]), rights)

        {:ok, []} ->
          {:ok, nil, rights}

        {:ok, _lines} when before != rights ->
          observed(refund_section(locale, ["commerce.refund.history.unavailable"]), rights)

        {:ok, lines} ->
          observed(refund_presentation(lines, locale), rights)
      end
    end

    defp observed({:ok, section}, rights), do: {:ok, section, rights}
    defp observed(_, _rights), do: :error

    defp session_current?(credentials) do
      match?({:ok, _}, Identity.authorize_canonical_session(credentials))
    end

    defp refund_presentation(lines, locale) do
      if Enum.all?(lines, &financial_line?/1),
        do: refund_lines_section(lines, locale),
        else: refund_section(locale, ["commerce.refund.history.unavailable"])
    end

    defp financial_line?(%{
           component: component,
           state: state,
           amount_minor: amount,
           currency: "ZAR"
         })
         when component in [:assessment, :plan] and state in [:owed, :processed] and
                is_integer(amount) and amount > 0,
         do: true

    defp financial_line?(_), do: false

    defp payer_refund_history(credentials, id) do
      case Process.get(@presentation_lines) do
        lines when is_list(lines) -> {:ok, lines}
        _ -> Commerce.read_fixture_payer_refund_history(credentials, id)
      end
    end

    defp between_observation_reads do
      case Process.get(@observation_gap) do
        action when is_function(action, 0) ->
          Process.delete(@observation_gap)
          action.()

        _ ->
          :ok
      end
    end

    defp refund_section(locale, keys) do
      with {:ok, title} <- CheckoutCopy.fetch("commerce.refund.history.title", locale),
           {:ok, lines} <- status_messages(keys, locale) do
        {:ok, %{title: title, lines: lines}}
      end
    end

    defp refund_lines_section(lines, locale) do
      with {:ok, title} <- CheckoutCopy.fetch("commerce.refund.history.title", locale),
           {:ok, messages} <- refund_lines(lines, locale) do
        {:ok, %{title: title, lines: messages}}
      end
    end

    # Copy that cannot be fetched fails the page closed rather than inventing wording.
    defp refund_lines(lines, locale) do
      Enum.reduce_while(lines, {:ok, []}, fn
        %{component: component, state: state, amount_minor: amount}, {:ok, acc} ->
          case CheckoutCopy.fetch("commerce.refund.#{component}.#{state}", locale, %{
                 "refund_amount" => CheckoutCopy.amount(amount, locale)
               }) do
            {:ok, line} -> {:cont, {:ok, acc ++ [line]}}
            _ -> {:halt, :error}
          end
      end)
    end

    defp receipt_amount({:ok, state}, terms, locale)
         when state in [:verified, :verified_grant_pending] do
      case CheckoutCopy.fetch("commerce.payment.receipt.amount", locale, %{
             "active_price" => CheckoutCopy.amount(terms.amount_minor, locale)
           }) do
        {:ok, text} -> text
        _ -> nil
      end
    end

    defp receipt_amount(_, _, _), do: nil

    defp handoff({:ok, state}, _credentials, %{purchase_id: id}, locale)
         when state in [:accepted, :prepared] do
      if Application.get_env(:new_you, :s2_checkout_fixture_listener) do
        handoff_copy(id, locale, "commerce.checkout.redirect.action")
      end
    end

    defp handoff({:ok, :unresolved}, credentials, %{purchase_id: id} = snapshot, locale) do
      case HostedCheckout.recover(credentials, snapshot, @scope) do
        {:ok, %{status: :retained, authorization_url: url}} when is_binary(url) and url != "" ->
          handoff_copy(id, locale, "commerce.checkout.redirect.resume")

        _ ->
          nil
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
          refunds: conn.assigns[:refunds],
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
      # The scoped native TEST delivery owner may now truthfully report an
      # already consumed assessment. Existing approved checkout receipt copy
      # contains no consumed key; do not claim unused access or mint new copy.
      for {component, state} <- Enum.sort(rights), state != :consumed do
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
