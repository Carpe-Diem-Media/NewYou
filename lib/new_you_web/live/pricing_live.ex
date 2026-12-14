defmodule NewYouWeb.PricingLive do
  @moduledoc false
  use NewYouWeb, :live_view
  import NewYouWeb.Dashboard
  alias NewYou.Commerce.OfferCatalogue
  alias NewYouWeb.{PricingTransport, PricingOperatorCopy}

  @impl true
  def mount(_, %{"identity_locale" => locale} = session, socket) when locale in ["en", "af"] do
    case OfferCatalogue.history(PricingTransport.credentials(session)) do
      {:ok, offers} ->
        socket = attach_hook(socket, :pricing_access, :handle_event, &check_access/3)

        {:ok,
         assign(socket,
           encrypted_session: Map.take(session, ["pricing_credentials"]),
           offers: offers,
           locale: locale,
           requests: %{},
           decision: nil,
           unresolved: false,
           message: nil
         )}

      _ ->
        {:ok, redirect(socket, to: "/login/magic")}
    end
  end

  def mount(_, _, socket), do: {:ok, redirect(socket, to: "/login/magic")}

  @impl true
  def handle_event(_, _, %{assigns: %{unresolved: true}} = socket), do: {:noreply, socket}

  def handle_event("draft", %{"offer" => attrs}, socket) do
    {request, socket} = request_id(socket, {"draft", attrs})
    result(socket, OfferCatalogue.draft(credentials(socket), attrs, request), "draft")
  end

  def handle_event("decision", %{"action" => action, "id" => id}, socket)
      when action in ["allocation", "publish", "withdraw"] do
    case Enum.find(socket.assigns.offers, &(&1.id == id)) do
      nil ->
        {:noreply, assign(socket, decision: nil)}

      offer ->
        {:noreply,
         assign(socket,
           decision: %{
             action: action,
             offer: offer,
             predecessor: predecessor(socket.assigns.offers, offer)
           }
         )}
    end
  end

  def handle_event("cancel", _, socket), do: {:noreply, assign(socket, decision: nil)}
  def handle_event("confirm", _, %{assigns: %{decision: nil}} = socket), do: {:noreply, socket}

  def handle_event("confirm", _, socket) do
    %{action: action, offer: offer, predecessor: predecessor} = socket.assigns.decision
    {request, socket} = request_id(socket, {action, offer.id, predecessor})

    result =
      case action do
        "allocation" ->
          OfferCatalogue.approve_allocation(credentials(socket), offer.id, request)

        "publish" ->
          OfferCatalogue.publish(
            credentials(socket),
            offer.id,
            blank_to_nil(predecessor),
            request
          )

        "withdraw" ->
          OfferCatalogue.withdraw(credentials(socket), offer.id, request)
      end

    result(socket, result, action)
  end

  def handle_event(_, _, socket), do: {:noreply, socket}

  defp check_access(_, _, socket) do
    case OfferCatalogue.history(credentials(socket)) do
      {:ok, offers} -> {:cont, assign(socket, offers: offers)}
      _ -> {:halt, redirect(socket, to: "/login/magic")}
    end
  end

  defp credentials(socket), do: PricingTransport.credentials(socket.assigns.encrypted_session)

  defp request_id(socket, key) do
    id = Map.get(socket.assigns.requests, key) || Ash.UUID.generate()
    {id, assign(socket, requests: Map.put(socket.assigns.requests, key, id))}
  end

  defp result(socket, {:ok, _}, action) do
    case OfferCatalogue.history(credentials(socket)) do
      {:ok, offers} ->
        key =
          case action do
            "allocation" -> "operator.pricing.allocation.approved"
            "publish" -> "operator.pricing.publish.success"
            "withdraw" -> "operator.pricing.withdraw.success"
            _ -> nil
          end

        {:noreply,
         assign(socket,
           offers: offers,
           requests: %{},
           decision: nil,
           message: key && copy(key, socket.assigns.locale)
         )}

      _ ->
        {:noreply, redirect(socket, to: "/login/magic")}
    end
  end

  defp result(socket, {:error, :forbidden}, _),
    do: {:noreply, redirect(socket, to: "/login/magic")}

  defp result(socket, {:error, reason}, _) do
    key =
      case reason do
        :stale -> "operator.pricing.version.stale"
        :invalid_terms -> "operator.pricing.amount.invalid"
        :invalid_discount -> "operator.pricing.discount.invalid"
        :invalid_allocation -> "operator.pricing.allocation.invalid"
        :allocation_required -> "operator.pricing.publish.ineligible"
        _ -> "operator.pricing.change.unknown"
      end

    {:noreply,
     assign(socket,
       decision: nil,
       requests: %{},
       unresolved: key == "operator.pricing.change.unknown",
       message: copy(key, socket.assigns.locale)
     )}
  end

  defp copy(key, locale), do: PricingOperatorCopy.get(key, locale)

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  defp predecessor(offers, offer) do
    case Enum.find(offers, &(&1.product == offer.product and &1.state == :approved)) do
      nil -> ""
      active -> active.id
    end
  end

  defp product(:assessment, locale), do: word(locale, "Assessment", "Assessering")
  defp product(:plan, _), do: "Plan"
  defp product(:bundle, locale), do: word(locale, "Bundle", "Bundel")
  defp state(:draft, locale), do: word(locale, "Draft", "Konsep")
  defp state(:approved, locale), do: word(locale, "Approved", "Goedgekeur")
  defp state(:superseded, locale), do: word(locale, "Superseded", "Vervang")
  defp state(:withdrawn, locale), do: word(locale, "Withdrawn", "Teruggetrek")
  defp word("af", _, af), do: af
  defp word(_, en, _), do: en

  @impl true
  def render(assigns) do
    ~H"""
    <.shell
      workspace={word(@locale, "Commerce", "Handel")}
      title={word(@locale, "Pricing & Offers", "Pryse en aanbiedinge")}
      language={@locale}
      links={[
        {word(@locale, "Pricing & Offers", "Pryse en aanbiedinge"), "hero-currency-dollar",
         "/operations/pricing"}
      ]}
    >
      <div class="pricing-workspace">
        <p>{word(@locale, "TEST · Synthetic offers", "TOETS · Sintetiese aanbiedinge")}</p>
        <p :if={@message} role="status">{@message}</p>
        <section class="desk__panel" aria-labelledby="new-offer-title">
          <h2 id="new-offer-title">{word(@locale, "Create a draft", "Skep ’n konsep")}</h2>
          <p>
            {word(
              @locale,
              "Enter amounts in minor units. For example, 100 represents R1.00.",
              "Voer bedrae in sent in. Byvoorbeeld, 100 verteenwoordig R1.00."
            )}
          </p>
          <form :if={!@unresolved} id="pricing-draft" phx-submit="draft">
            <label>{word(@locale, "Product", "Produk")}
            <select name="offer[product]" required>
              <option value="assessment">{word(@locale, "Assessment", "Assessering")}</option><option value="plan">
                {word(@locale, "Plan", "Plan")}
              </option><option value="bundle">
                {word(@locale, "Bundle", "Bundel")}
              </option>
            </select></label>
            <input type="hidden" name="offer[currency]" value="ZAR" />
            <label :for={
              {field, label} <- [
                {"amount_minor", word(@locale, "Total", "Totaal")},
                {"assessment_list_minor",
                 word(@locale, "Assessment list price", "Assessering lysprys")},
                {"plan_list_minor", word(@locale, "Plan list price", "Plan lysprys")},
                {"assessment_discount_minor",
                 word(@locale, "Assessment discount", "Assessering afslag")},
                {"plan_discount_minor", word(@locale, "Plan discount", "Plan afslag")}
              ]
            }>{label}
            <input type="number" min="0" step="1" name={"offer[#{field}]"} value="0" required /></label>
            <button type="submit">{word(@locale, "Create draft", "Skep konsep")}</button>
          </form>
        </section>
        <section class="desk__panel" aria-labelledby="offer-history-title">
          <h2 id="offer-history-title">{word(@locale, "Offer history", "Aanbiedinggeskiedenis")}</h2>
          <p :if={@offers == []}>{word(@locale, "No offers yet.", "Nog geen aanbiedinge nie.")}</p>
          <article :for={offer <- @offers} id={"offer-#{offer.id}"}>
            <h3>{product(offer.product, @locale)} · {offer.price_version}</h3>
            <dl>
              <dt>{word(@locale, "State", "Status")}</dt><dd>{state(offer.state, @locale)}</dd>
              <dt>
                {word(@locale, "Currency and total (minor units)", "Geldeenheid en totaal (sent)")}
              </dt><dd>
                {offer.currency} {offer.amount_minor}
              </dd>
              <dt>
                {word(@locale, "Assessment list price / discount", "Assessering lysprys / afslag")}
              </dt><dd>
                {offer.assessment_list_minor} / {offer.assessment_discount_minor}
              </dd>
              <dt>{word(@locale, "Plan list price / discount", "Plan lysprys / afslag")}</dt><dd>
                {offer.plan_list_minor} / {offer.plan_discount_minor}
              </dd>
              <dt>{word(@locale, "Promotion version", "Promosieweergawe")}</dt><dd>
                {offer.promotion_version || "—"}
              </dd>
              <dt>{word(@locale, "Allocation version", "Verdelingsweergawe")}</dt><dd>
                {offer.allocation_version || "—"}
              </dd>
              <dt>{word(@locale, "Approval", "Goedkeuring")}</dt><dd>
                {offer.approval_id || word(@locale, "Not approved", "Nie goedgekeur nie")}
              </dd>
              <dt>{word(@locale, "Allocation approval", "Toewysingsgoedkeuring")}</dt><dd>
                {offer.allocation_approval_id || Map.get(offer, :pending_allocation_id) ||
                  word(@locale, "Not approved", "Nie goedgekeur nie")}
              </dd>
              <dt>{word(@locale, "English disclosure", "Engelse bekendmaking")}</dt><dd>
                {offer.disclosure_en_id || word(@locale, "Not approved", "Nie goedgekeur nie")}
              </dd>
              <dt>{word(@locale, "Afrikaans disclosure", "Afrikaanse bekendmaking")}</dt><dd>
                {offer.disclosure_af_id || word(@locale, "Not approved", "Nie goedgekeur nie")}
              </dd>
            </dl>
            <button
              :if={
                !@unresolved and offer.state == :draft and offer.product == :bundle and
                  is_nil(offer.pending_allocation_id)
              }
              phx-click="decision"
              phx-value-action="allocation"
              phx-value-id={offer.id}
            >{copy("operator.pricing.allocation.action", @locale)}</button>
            <button
              :if={!@unresolved and offer.state == :draft}
              phx-click="decision"
              phx-value-action="publish"
              phx-value-id={offer.id}
            >{copy("operator.pricing.publish.action", @locale)}</button>
            <button
              :if={!@unresolved and offer.state == :approved}
              phx-click="decision"
              phx-value-action="withdraw"
              phx-value-id={offer.id}
            >{copy("operator.pricing.withdraw.action", @locale)}</button>
          </article>
        </section>
        <section :if={@decision} class="desk__panel" aria-labelledby="decision-title">
          <h2 id="decision-title" tabindex="-1" phx-mounted={JS.focus()}>
            {copy(
              case @decision.action do
                "allocation" -> "shared.confirm.approve.title"
                "publish" -> "shared.confirm.publish.title"
                "withdraw" -> "operator.pricing.withdraw.title"
              end,
              @locale
            )}
          </h2>
          <p>{copy("operator.pricing.#{@decision.action}.body", @locale)}</p>
          <p :if={@decision.action in ["publish", "withdraw"]}>
            {copy("operator.pricing.history.body", @locale)}
          </p>
          <p>
            {product(@decision.offer.product, @locale)} · {@decision.offer.price_version} · {@decision.offer.currency} {@decision.offer.amount_minor}
          </p>
          <p>{word(@locale, "Amounts in minor units", "Bedrae in sent")}</p>
          <p>
            {word(@locale, "Assessment", "Assessering")}: {@decision.offer.assessment_list_minor} - {@decision.offer.assessment_discount_minor} = {@decision.offer.assessment_list_minor -
              @decision.offer.assessment_discount_minor}
          </p>
          <p>
            {word(@locale, "Plan", "Plan")}: {@decision.offer.plan_list_minor} - {@decision.offer.plan_discount_minor} = {@decision.offer.plan_list_minor -
              @decision.offer.plan_discount_minor}
          </p>
          <p>{word(@locale, "Promotion", "Promosie")}: {@decision.offer.promotion_version || "—"}</p>
          <div :for={current <- Enum.filter(@offers, &(&1.id == @decision.predecessor))}>
            <p>
              {word(@locale, "Current offer", "Huidige aanbod")}: {product(current.product, @locale)} · {current.price_version} · {current.currency} {current.amount_minor}
            </p>
            <p>
              {word(@locale, "Assessment", "Assessering")}: {current.assessment_list_minor} - {current.assessment_discount_minor}
            </p>
            <p>
              {word(@locale, "Plan", "Plan")}: {current.plan_list_minor} - {current.plan_discount_minor}
            </p>
          </div>
          <button phx-click="confirm">{copy("operator.pricing.#{@decision.action}.action", @locale)}</button>
          <button phx-click="cancel">{copy("shared.action.cancel", @locale)}</button>
        </section>
      </div>
    </.shell>
    """
  end
end
