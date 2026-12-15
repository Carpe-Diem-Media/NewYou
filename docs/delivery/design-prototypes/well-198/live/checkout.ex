defmodule NewYouWeb.CheckoutDesignPrototype do
  @moduledoc "Isolated FP-002 S2 LiveView with synthetic fixtures for design review."

  use Phoenix.LiveView, layout: false

  import NewYouWeb.Components.Design.Button
  import NewYouWeb.Components.Design.Field
  import Phoenix.Component

  @external_resource Path.join(__DIR__, "copy.json")
  @copy @external_resource |> File.read!() |> Jason.decode!()
  @offers [{"assessment", 249}, {"plan", 399}, {"bundle", 549}]
  @statuses ~w(pending ambiguous paid confirmed)
  @exits ~w(return missing cancel timeout)

  embed_templates "pages/*"

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       screen: :cart,
       offer: nil,
       available: true,
       locale: 0,
       reviewed: false,
       email: nil,
       errors: %{},
       status: "pending",
       entry: "return",
       checked: false,
       offers: @offers,
       statuses: @statuses,
       exits: @exits
     )}
  end

  @impl true
  def handle_event("language", _, socket),
    do: {:noreply, update(socket, :locale, &(1 - &1))}

  def handle_event("browse", _, socket), do: {:noreply, assign(socket, :screen, :offers)}
  def handle_event("cart", _, socket), do: {:noreply, assign(socket, :screen, :cart)}

  def handle_event("choose", %{"offer" => offer}, %{assigns: %{screen: :offers}} = socket) do
    case List.keyfind(@offers, offer, 0) do
      nil ->
        {:noreply, socket}

      fixture ->
        {:noreply,
         assign(socket,
           screen: :cart,
           offer: fixture,
           available: true,
           reviewed: false,
           email: nil,
           errors: %{}
         )}
    end
  end

  def handle_event("remove", _, socket), do: {:noreply, assign(socket, screen: :cart, offer: nil)}

  def handle_event("withdraw", _, %{assigns: %{screen: :cart}} = socket),
    do: {:noreply, assign(socket, :available, false)}

  def handle_event("checkout", _, socket) do
    if purchasable?(socket.assigns) and socket.assigns.screen in [:cart, :review] do
      {:noreply, assign(socket, :screen, :checkout)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("sample", _, %{assigns: %{screen: :checkout}} = socket),
    do: {:noreply, assign(socket, email: "alex@example.test", errors: %{})}

  def handle_event("review", params, %{assigns: %{screen: :checkout}} = socket) do
    email = if params["email"] == "alex@example.test", do: params["email"]
    reviewed = params["reviewed"] == "true"
    errors = %{email: if(!email, do: "emailError"), reviewed: if(!reviewed, do: "checkError")}
    screen = if email && reviewed, do: :review, else: :checkout
    socket = assign(socket, screen: screen, email: email, reviewed: reviewed, errors: errors)

    socket =
      if screen == :checkout do
        push_event(socket, "checkout:focus", %{id: if(email, do: "reviewed", else: "email")})
      else
        socket
      end

    {:noreply, socket}
  end

  def handle_event("handoff", _, %{assigns: %{screen: :review}} = socket),
    do: {:noreply, assign(socket, :screen, :hosted)}

  def handle_event("exit", %{"entry" => entry}, %{assigns: %{screen: :hosted}} = socket)
      when entry in @exits do
    status = if entry in ~w(cancel timeout), do: "ambiguous", else: "pending"
    {:noreply, assign(socket, screen: :status, entry: entry, status: status, checked: false)}
  end

  def handle_event("fixture", %{"status" => status}, %{assigns: %{screen: :status}} = socket)
      when status in @statuses,
      do: {:noreply, assign(socket, status: status, checked: false)}

  def handle_event("refresh", _, %{assigns: %{screen: :status}} = socket),
    do: {:noreply, assign(socket, :checked, true)}

  def handle_event(_, _, socket), do: {:noreply, socket}

  defp text(_, nil), do: nil
  defp text(locale, key), do: @copy |> Map.fetch!(key) |> Enum.fetch!(locale)
  defp money(0, amount), do: "ZAR #{amount}.00"
  defp money(1, amount), do: "ZAR #{amount},00"

  defp purchasable?(%{available: true, offer: {offer, _}}), do: offer != "bundle"
  defp purchasable?(_), do: false

  defp entry_key("return"), do: "returnNote"
  defp entry_key("missing"), do: "missingNote"
  defp entry_key("cancel"), do: "cancelledNote"
  defp entry_key("timeout"), do: "timeoutNote"

  defp status_detail(%{status: "confirmed", offer: {offer, _}}), do: offer <> "Right"
  defp status_detail(%{status: status}), do: status <> "Body"

  @impl true
  def render(assigns) do
    ~H"""
    <div
      id="checkout-prototype"
      lang={if @locale == 0, do: "en", else: "af"}
      class="min-h-screen bg-design-canvas font-design-sans text-design-ink"
    >
      <header class="border-b border-design-hairline bg-design-surface">
        <div class="mx-auto flex max-w-6xl flex-wrap items-center justify-between gap-4 px-4 py-3">
          <strong class="text-xl">NewYou</strong>
          <p class="text-sm">{text(@locale, "draft")}</p>
          <.secondary_button
            id="language"
            phx-click="language"
            lang={if @locale == 0, do: "af", else: "en"}
          >
            {if @locale == 0, do: "Afrikaans", else: "English"}
          </.secondary_button>
        </div>
      </header>
      <main class="mx-auto max-w-6xl px-4 py-8">
        <.cart :if={@screen == :cart} {assigns} />
        <.offers :if={@screen == :offers} {assigns} />
        <.checkout :if={@screen == :checkout} {assigns} />
        <.review :if={@screen == :review} {assigns} />
        <.hosted :if={@screen == :hosted} {assigns} />
        <.status :if={@screen == :status} {assigns} />
      </main>
    </div>
    """
  end
end
