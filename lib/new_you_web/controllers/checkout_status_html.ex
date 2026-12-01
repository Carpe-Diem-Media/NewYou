if Mix.env() == :test do
  defmodule NewYouWeb.CheckoutStatusHTML do
    @moduledoc false
    use NewYouWeb, :html

    import NewYouWeb.Components.Design.Button, only: [primary_button: 1, secondary_button: 1]

    embed_templates "checkout_status_html/*"
  end
end
