alias NewYou.Commerce.{
  FixtureReconciliation,
  HostedPaymentReceipt,
  ReconciliationObservation,
  ReconciliationWindow
}

true = Mix.env() != :test
nil = Process.whereis(NewYou.Repo)
now = DateTime.utc_now()
id = Ecto.UUID.generate()

{:error, :provider_disabled} =
  FixtureReconciliation.open(:payment, DateTime.add(now, -60), now, now)

{:error, :provider_disabled} =
  FixtureReconciliation.read_page(id, now, fn _, _, _, _ ->
    raise "non-TEST release called the fixture feed"
  end)

{:error, :provider_disabled} = FixtureReconciliation.resume(id, now)
{:error, :provider_disabled} = FixtureReconciliation.qualify(id, now)
{:error, :provider_disabled} = FixtureReconciliation.status(id)

for resource <- [ReconciliationWindow, ReconciliationObservation] do
  [] = Ash.Resource.Info.actions(resource)
  [] = AshOban.Info.oban_triggers_and_scheduled_actions(resource)
end

%{constraints: constraints} = Ash.Resource.Info.attribute(HostedPaymentReceipt, :source)
false = :discovery in Keyword.fetch!(constraints, :one_of)

false = Code.ensure_loaded?(NewYou.Commerce.FixtureReconciliationWork)
false = Code.ensure_loaded?(NewYou.Commerce.FixtureReconciliationEvidence)

IO.puts("WELL235_PROVIDER_DISABLED")
