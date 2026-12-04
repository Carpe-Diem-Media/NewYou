alias Ecto.Adapters.SQL.Sandbox
alias NewYou.Repo
alias NewYou.Commerce.FixtureRefund

%{"refund_id" => id, "phase" => phase} = payload = IO.gets("") |> Jason.decode!()
:ok = Sandbox.checkout(Repo, sandbox: false)

try do
  if phase == "paystack_reconciliation" do
    %{"intent_id" => intent_id, "port" => port, "certificate" => certificate} = payload
    listener = %{port: port, certificate: Base.decode64!(certificate)}

    {:ok, %{status: :processed}} =
      NewYou.Commerce.PaystackRefundDispatch.reconcile(intent_id, listener)

    %{state: :processed} = Ash.get!(FixtureRefund, id, authorize?: false)
  else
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
  end

  IO.puts("WELL221_COMPLETED")
after
  Sandbox.checkin(Repo)
end
