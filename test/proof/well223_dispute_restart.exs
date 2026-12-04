alias Ecto.Adapters.SQL.Sandbox
alias NewYou.Commerce.{FixtureDispute, FixtureDisputeReceipt}

alias NewYou.Commerce.Workers.{
  DeliverFixtureDispute,
  ProcessFixtureDisputeReceipt,
  ReadFixtureDispute
}

alias NewYou.Proof.{CommerceRecovery, FixtureFailure}
alias NewYou.Repo

require Ash.Query

result =
  FixtureFailure.capture(:commerce_restart, fn ->
    %{"id" => id} = payload = IO.gets("") |> Jason.decode!()
    terminal = if payload["terminal"] == "lost", do: :lost, else: :restored
    effect_only? = payload["phase"] == "effect"
    :ok = Sandbox.checkout(Repo, sandbox: false)

    try do
      IO.puts("P815_STARTED")
      IO.puts("P815_OPERATION")

      if payload["phase"] == "receipt" do
        %{state: :pending, source: :webhook, payment_id: payment_id} =
          Ash.get!(FixtureDisputeReceipt, id, authorize?: false)

        worker = ProcessFixtureDisputeReceipt
        before = CommerceRecovery.jobs(worker, id)
        CommerceRecovery.drain!({FixtureDisputeReceipt, :process})
        IO.puts("P815_CHECKPOINT")
        IO.puts("P815_PHASE_COMMERCE_RECEIPT")

        [{_, "completed"}] = jobs = CommerceRecovery.jobs(worker, id) -- before

        %{state: :applied, payment_id: ^payment_id, dispute_id: dispute_id} =
          receipt = Ash.get!(FixtureDisputeReceipt, id, authorize?: false)

        %{state: :contested, effect_version: 1} =
          FixtureDispute
          |> Ash.Query.filter(payment_id == ^payment_id and dispute_id == ^dispute_id)
          |> Ash.read_one!(authorize?: false)

        IO.puts("P815_PHASE_COMMERCE_REPLAY")
        AshOban.Test.refute_would_schedule(receipt, :process)
        CommerceRecovery.drain!({FixtureDisputeReceipt, :process})
        ^jobs = CommerceRecovery.jobs(worker, id) -- before
      else
        %FixtureDispute{} = Ash.get!(FixtureDispute, id, authorize?: false)

        unless effect_only? do
          IO.puts("P815_PHASE_COMMERCE_READ")
          before = CommerceRecovery.jobs(ReadFixtureDispute, id)
          CommerceRecovery.drain!({FixtureDispute, :read_due})
          [{_, "completed"}] = CommerceRecovery.jobs(ReadFixtureDispute, id) -- before
        end

        %{state: ^terminal, effect_version: version, acknowledged_version: ack} =
          Ash.get!(FixtureDispute, id, authorize?: false)

        true = ack < version
        before = CommerceRecovery.jobs(DeliverFixtureDispute, id)

        # An already queued worker may complete in place.
        completed_before = Enum.filter(before, fn {_, state} -> state == "completed" end)
        IO.puts("P815_PHASE_COMMERCE_DELIVERY")
        CommerceRecovery.drain!({FixtureDispute, :deliver})
        IO.puts("P815_CHECKPOINT")
        IO.puts("P815_PHASE_COMMERCE_ACK")

        %{
          state: ^terminal,
          conflict?: false,
          effect_version: ^version,
          acknowledged_version: ^version
        } = dispute = Ash.get!(FixtureDispute, id, authorize?: false)

        jobs = CommerceRecovery.jobs(DeliverFixtureDispute, id)

        [{_, "completed"}] =
          Enum.filter(jobs, fn {_, state} -> state == "completed" end) -- completed_before

        IO.puts("P815_PHASE_COMMERCE_REPLAY")
        AshOban.Test.refute_would_schedule(dispute, :deliver)

        if effect_only? do
          CommerceRecovery.drain!({FixtureDispute, :deliver})
          ^jobs = CommerceRecovery.jobs(DeliverFixtureDispute, id)
        end
      end

      :ok
    after
      :ok = Sandbox.checkin(Repo)
    end
  end)

case result do
  {:returned, :ok} ->
    IO.puts("WELL223_COMPLETED")

  {:raised, _, %FixtureFailure{category: "DBConnection.ConnectionError"}, _} ->
    IO.puts("P815_FAILURE_CLASS_DBConnection.ConnectionError")
    System.halt(1)

  {:raised, _, _, _} ->
    IO.puts("P815_FAILURE_CLASS_COMMERCE_RESTART")
    System.halt(1)
end
