alias Ecto.Adapters.SQL.Sandbox
alias NewYou.Repo
alias NewYou.Commerce.FixtureRefund

%{"refund_id" => id, "phase" => phase} = payload = IO.gets("") |> Jason.decode!()
:ok = Sandbox.checkout(Repo, sandbox: false)

try do
  if phase in ["paystack_reconciliation", "paystack_empty_reconciliation"] do
    %{"intent_id" => intent_id} = payload
    intent_resource = NewYou.Commerce.PaystackRefundIntent

    worker = NewYou.Commerce.Workers.ReadPaystackRefund
    scheduler = NewYou.Commerce.Schedulers.ReadPaystackRefund
    target = [worker: worker, args: %{"primary_key" => %{"id" => intent_id}}]

    [] = Oban.Testing.all_enqueued(Repo, target)
    candidate = Ash.get!(intent_resource, intent_id, authorize?: false)
    AshOban.Test.assert_would_schedule(candidate, :read_due)

    :ok = Oban.Testing.perform_job(scheduler, %{}, repo: Repo)
    [%Oban.Job{queue: "commerce_paystack_refund"} = job] = Oban.Testing.all_enqueued(Repo, target)

    # Drain only the scheduler-created target, even if the shared TEST database
    # has other due jobs. Restore the original queue for fixture cleanup.
    queue = "well221_" <> String.replace(intent_id, "-", "")
    {:ok, isolated} = Oban.update_job(job, %{queue: queue})

    try do
      %{success: 1, failure: 0, discard: 0} = Oban.drain_queue(queue: queue)
      %{state: "completed", attempt: 1} = Repo.get!(Oban.Job, job.id)
    after
      {:ok, _} = Oban.update_job(isolated, %{queue: job.queue})
    end

    %{reconcile_after: due, reconcile_round: 1} =
      intent =
      Ash.get!(intent_resource, intent_id, authorize?: false)

    case phase do
      "paystack_reconciliation" ->
        nil = due
        %{state: :processed} = Ash.get!(FixtureRefund, id, authorize?: false)

      "paystack_empty_reconciliation" ->
        %DateTime{} = due

        %{state: :owed, processed_receipt_id: nil} =
          Ash.get!(FixtureRefund, id, authorize?: false)
    end

    AshOban.Test.refute_would_schedule(intent, :read_due)
    :ok = Oban.Testing.perform_job(scheduler, %{}, repo: Repo)
    [] = Oban.Testing.all_enqueued(Repo, target)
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
