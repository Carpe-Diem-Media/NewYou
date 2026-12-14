alias Ecto.Adapters.SQL.Sandbox
alias NewYou.Commerce.{FixtureRefund, OfferAdmission, Purchase}
alias NewYou.Repo

input = IO.gets("") |> Jason.decode!()
:ok = Sandbox.checkout(Repo, sandbox: false)

try do
  purchase = Ash.get!(Purchase, input["purchase_id"], authorize?: false)
  snapshot = OfferAdmission.bound_snapshot(purchase)
  refund = Ash.get!(FixtureRefund, input["refund_id"], authorize?: false)
  component = String.to_existing_atom(input["component"])

  unless snapshot.terms.quote_id == input["quote_id"] and
           snapshot.terms.price_version == input["price_version"] and
           snapshot.terms.disclosure_id == input["disclosure_id"] and
           OfferAdmission.accepted_component_minor(snapshot.terms, component) == input["amount"] and
           refund.allocation == component and refund.amount_minor == input["amount"] and
           refund.state == :processed do
    raise "accepted refund history changed after restart"
  end

  IO.puts("S1_COMPLETED")
after
  Sandbox.checkin(Repo)
end
