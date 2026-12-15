alias Ecto.Adapters.SQL.Sandbox
alias NewYou.Commerce.{PaystackRefundIntent, PaystackRefundUnresolvedObservation}
alias NewYou.Repo
require Ash.Query

%{"intent_id" => intent_id, "provider_refund_id" => provider_refund_id} =
  IO.gets("") |> Jason.decode!()

:ok = Sandbox.checkout(Repo, sandbox: false)

try do
  %{state: :unresolved, claim_id: claim} =
    Ash.get!(PaystackRefundIntent, intent_id, authorize?: false)

  true = is_binary(claim)

  [%{provider_refund_id: ^provider_refund_id}] =
    PaystackRefundUnresolvedObservation
    |> Ash.Query.filter(intent_id == ^intent_id)
    |> Ash.read!(authorize?: false)

  IO.puts("WELL286_RETAINED")
after
  Sandbox.checkin(Repo)
end
