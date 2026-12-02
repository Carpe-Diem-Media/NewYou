alias Ecto.Adapters.SQL.Sandbox
alias NewYou.Repo
alias NewYou.Commerce.FixtureRefund

%{"refund_id" => id, "phase" => phase} = IO.gets("") |> Jason.decode!()
:ok = Sandbox.checkout(Repo, sandbox: false)

try do
  trigger =
    case phase do
      "read" -> :read_due
      "acknowledge" -> :deliver
    end

  %{success: success, failure: 0, discard: 0, queues_not_drained: []} =
    AshOban.Test.schedule_and_run_triggers({FixtureRefund, trigger})

  true = success > 0
  refund = Ash.get!(FixtureRefund, id, authorize?: false)
  %{state: :processed} = refund

  if phase == "acknowledge" do
    # Scheduler success can count only the scheduler or another refund.
    # Completion of this delivery requires the target's persisted ack.
    true = match?(%{acknowledged_at: %DateTime{}}, refund)
  end

  IO.puts("WELL221_COMPLETED")
after
  Sandbox.checkin(Repo)
end
