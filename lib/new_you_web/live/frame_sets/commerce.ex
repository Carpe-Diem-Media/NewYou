defmodule NewYouWeb.FrameSets.Commerce do
  @moduledoc false
  def frames,
    do: [
      {:offer_selection, "Choose your programme", "Offers", "hills",
       [
         {:title, "Heading", "h2", "Choose how you would like to join"},
         {:body, "Description", ".commerce-intro",
          "A four-week programme about temperament and everyday wellness."}
       ]},
      {:checkout, "Checkout", "Commerce", "hills",
       [
         {:title, "Heading", "h2", "Your next four weeks start here"},
         {:body, "Description", ".commerce-intro", "Review your selection before you continue."}
       ]},
      {:checkout_processing, "Payment processing", "Commerce", "hills",
       [
         {:title, "Heading", "h2", "Your payment is processing"},
         {:body, "Description", ".commerce-intro",
          "This demonstration shows what happens while a payment is being confirmed."}
       ]},
      {:checkout_pending, "Payment pending", "Commerce", "hills",
       [
         {:title, "Heading", "h2", "Your payment is pending"},
         {:body, "Description", ".commerce-intro",
          "We are waiting for confirmation. You can return to your account while you wait."}
       ]},
      {:checkout_failed, "Payment failed", "Commerce", "hills",
       [
         {:title, "Heading", "h2", "Your payment did not go through"},
         {:body, "Description", ".commerce-intro",
          "No payment was taken in this demonstration. You can try again."}
       ]},
      {:purchase_confirmation, "Purchase confirmation", "Commerce", "hills",
       [
         {:title, "Heading", "h2", "Your programme is ready"},
         {:body, "Description", ".commerce-intro", "Your wellness rhythm is now in your library."}
       ]},
      {:subscription_management, "Subscription management", "Account", "hills",
       [
         {:title, "Heading", "h2", "Your membership"},
         {:body, "Description", ".commerce-intro",
          "Manage your sample membership and see what comes next."}
       ]},
      {:purchases, "Purchases", "Account", "hills",
       [
         {:title, "Heading", "h2", "Your purchases"},
         {:body, "Description", ".commerce-intro",
          "Find your programmes and example invoices in one place."}
       ]},
      {:invoice_example, "Example invoice", "Account", "hills",
       [
         {:title, "Heading", "h2", "Invoice"},
         {:body, "Description", ".commerce-intro",
          "A sample invoice for your four-week programme."}
       ]}
    ]
end
