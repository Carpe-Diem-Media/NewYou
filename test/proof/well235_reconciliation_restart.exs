alias Ecto.Adapters.SQL.Sandbox
alias NewYou.Commerce.{FixtureReconciliation, ReconciliationWindow}
alias NewYou.Repo

defmodule NewYou.Well235RestartSource do
  @moduledoc false

  def fetch_page(:payment, _, _, 0), do: {:ok, [%{"fixture_slot" => 1}], 1}
  def fetch_page(:payment, _, _, 1), do: {:ok, [%{"fixture_slot" => 2}], :terminal}
end

%{"window_id" => id, "position" => position} = IO.gets("") |> Jason.decode!()
:ok = Sandbox.checkout(Repo, sandbox: false)

try do
  Application.put_env(:new_you, :fixture_reconciliation_source, NewYou.Well235RestartSource)

  {:ok, %{position: ^position}} = FixtureReconciliation.status(id)

  %{failure: 0, discard: 0, queues_not_drained: []} =
    AshOban.Test.schedule_and_run_triggers({ReconciliationWindow, :read_page})

  expected = position + 1

  {:ok, %{position: ^expected, unresolved: ^expected, complete?: false}} =
    FixtureReconciliation.status(id)

  IO.puts("WELL235_COMPLETED")
after
  Sandbox.checkin(Repo)
end
