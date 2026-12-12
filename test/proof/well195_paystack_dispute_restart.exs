IO.puts("P815_STARTED")
alias Ecto.Adapters.SQL.Sandbox
alias NewYou.Repo
alias NewYou.Commerce.{PaystackDisputeCase, PaystackDisputeReceipt, Purchase}

defmodule NewYou.Well195DisputeRestartProof do
  @moduledoc false

  alias NewYou.Commerce.PaystackDisputeCase
  require Ash.Query

  def run(%{
        "case_id" => id,
        "mode" => "reservation_worker_cut",
        "port" => port,
        "certificate" => encoded
      }) do
    set_read_environment(id, port, encoded)
    assert_case(id, :unresolved, 0, 0)

    {worker, monitor} =
      spawn_monitor(fn ->
        receive do
          :perform ->
            Sandbox.unboxed_run(Repo, fn ->
              Oban.Testing.perform_job(
                NewYou.Commerce.Workers.ReadPaystackDisputeCase,
                %{"primary_key" => %{"id" => id}},
                repo: Repo
              )
            end)
        end
      end)

    handler = {__MODULE__, make_ref()}
    worker_start_handler = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach(
        handler,
        [:new_you, :commerce, :paystack_dispute, :reservation_committed],
        fn _, _, _, target -> if self() == target, do: Process.exit(self(), :kill) end,
        worker
      )

    :ok =
      :telemetry.attach(
        worker_start_handler,
        [:oban, :job, :start],
        fn _, _, metadata, {target, owner} ->
          if self() == target and
               metadata.worker == inspect(NewYou.Commerce.Workers.ReadPaystackDisputeCase) do
            send(owner, :well195_generated_read_worker_started)
          end
        end,
        {worker, self()}
      )

    send(worker, :perform)

    try do
      receive do
        {:DOWN, ^monitor, :process, ^worker, :killed} -> :ok
      after
        3_000 -> raise "generated read worker did not reach the reservation checkpoint"
      end
    after
      :telemetry.detach(handler)
      :telemetry.detach(worker_start_handler)
    end

    receive do
      :well195_generated_read_worker_started -> :ok
    after
      1_000 -> raise "reservation checkpoint ran outside the generated read worker"
    end

    current = Ash.get!(PaystackDisputeCase, id, authorize?: false)
    true = current.read_round == 1
    true = is_binary(current.read_token)
    true = is_nil(current.last_receipt_id)

    receipts =
      PaystackDisputeReceipt
      |> Ash.Query.filter(payment_id == ^current.payment_id)
      |> Ash.read!(authorize?: false)

    true = receipts == []
    IO.puts("WELL195_COMPLETED")
    :ok
  end

  def run(%{"case_id" => id, "mode" => "effect_only"}) do
    current = Ash.get!(PaystackDisputeCase, id, authorize?: false)
    true = current.acknowledged_version < current.effect_version

    %{success: count, failure: 0, discard: 0, queues_not_drained: []} =
      AshOban.Test.schedule_and_run_triggers({PaystackDisputeCase, :deliver})

    true = count >= 1
    current = Ash.get!(PaystackDisputeCase, id, authorize?: false)
    true = current.acknowledged_version == current.effect_version
    AshOban.Test.refute_would_schedule(current, :deliver)
    IO.puts("WELL195_COMPLETED")
    :ok
  end

  def run(%{
        "case_id" => id,
        "mode" => "reservation_recovery",
        "port" => port,
        "certificate" => encoded
      }) do
    set_read_environment(id, port, encoded)
    assert_case(id, :unresolved, 0, 0)

    current = Ash.get!(PaystackDisputeCase, id, authorize?: false)
    true = current.read_round == 1
    true = is_binary(current.read_token)
    true = is_nil(current.last_receipt_id)

    {:ok, {:ok, %PaystackDisputeCase{}}} =
      Ash.transact(Purchase, fn ->
        current = Ash.get!(PaystackDisputeCase, id, authorize?: false)

        Ash.update(current, %{},
          action: :expire_read_backoff_for_test,
          authorize?: false
        )
      end)

    %{success: read_count, failure: 0, discard: 0, queues_not_drained: []} =
      AshOban.Test.schedule_and_run_triggers({PaystackDisputeCase, :read_due})

    true = read_count >= 1
    assert_case(id, :contested, 1, 0)

    current = Ash.get!(PaystackDisputeCase, id, authorize?: false)
    true = current.read_round == 2
    true = is_nil(current.read_token)
    true = not is_nil(current.last_receipt_id)
    AshOban.Test.refute_would_schedule(current, :read_due)

    %{success: delivery_count, failure: 0, discard: 0, queues_not_drained: []} =
      AshOban.Test.schedule_and_run_triggers({PaystackDisputeCase, :deliver})

    true = delivery_count >= 1
    current = Ash.get!(PaystackDisputeCase, id, authorize?: false)
    true = current.acknowledged_version == current.effect_version
    AshOban.Test.refute_would_schedule(current, :deliver)
    IO.puts("WELL195_COMPLETED")
    :ok
  end

  def run(%{"case_id" => id, "mode" => "read_recovery", "port" => port, "certificate" => encoded}) do
    set_read_environment(id, port, encoded)

    %{success: count, failure: 0, discard: 0, queues_not_drained: []} =
      AshOban.Test.schedule_and_run_triggers({PaystackDisputeCase, :read_due})

    true = count >= 2
    assert_case(id, :contested, 1, 0)
    current = Ash.get!(PaystackDisputeCase, id, authorize?: false)
    AshOban.Test.refute_would_schedule(current, :read_due)
    IO.puts("WELL195_COMPLETED")
    :ok
  end

  def run(%{
        "case_id" => id,
        "mode" => "read_exhaustion",
        "port" => port,
        "certificate" => encoded
      }) do
    set_read_environment(id, port, encoded)

    Enum.each(1..6, fn expected_round ->
      %{success: count, failure: 0, discard: 0, queues_not_drained: []} =
        AshOban.Test.schedule_and_run_triggers({PaystackDisputeCase, :read_due})

      true = count >= 1
      current = Ash.get!(PaystackDisputeCase, id, authorize?: false)
      true = current.read_round == expected_round

      if expected_round < 6 do
        Ash.update!(current, %{}, action: :expire_read_backoff_for_test, authorize?: false)
      end
    end)

    exhausted = Ash.get!(PaystackDisputeCase, id, authorize?: false)
    true = exhausted.read_round == 6
    true = is_nil(exhausted.read_after)
    true = is_nil(exhausted.read_token)
    AshOban.Test.refute_would_schedule(exhausted, :read_due)

    %{success: count, failure: 0, discard: 0, queues_not_drained: []} =
      AshOban.Test.schedule_and_run_triggers({PaystackDisputeCase, :read_due})

    true = count >= 1
    assert_case(id, :lost, exhausted.effect_version, exhausted.acknowledged_version)
    IO.puts("WELL195_COMPLETED")
    :ok
  end

  def run(%{"case_id" => id, "port" => port, "certificate" => encoded}) do
    set_read_environment(id, port, encoded)
    assert_case(id, :contested, 1, 1)

    %{success: read_count, failure: 0, discard: 0, queues_not_drained: []} =
      AshOban.Test.schedule_and_run_triggers({PaystackDisputeCase, :read_due})

    true = read_count >= 1
    assert_case(id, :unresolved, 1, 1)

    case_record = Ash.get!(PaystackDisputeCase, id, authorize?: false)
    receipt = Ash.get!(PaystackDisputeReceipt, case_record.last_receipt_id, authorize?: false)
    proof = terminal_proof(case_record, receipt, :restored)

    Ash.update!(
      case_record,
      %{
        outcome: :restored,
        evidence_receipt_id: case_record.last_receipt_id,
        component_scope: :payment,
        terminal_evidence: proof
      },
      action: :qualify_test_outcome,
      authorize?: false
    )

    assert_case(id, :restored, 2, 1)

    %{success: count, failure: 0, discard: 0, queues_not_drained: []} =
      AshOban.Test.schedule_and_run_triggers({PaystackDisputeCase, :deliver})

    true = count >= 1
    assert_case(id, :restored, 2, 2)
    IO.puts("WELL195_COMPLETED")
    :ok
  end

  defp set_read_environment(id, port, encoded) do
    certificate = Base.decode64!(encoded)

    System.put_env("NEW_YOU_PAYSTACK_TEST_DISPUTE_READ_ID", id)
    System.put_env("NEW_YOU_PAYSTACK_TEST_DISPUTE_READ_PORT", Integer.to_string(port))
    System.put_env("NEW_YOU_PAYSTACK_TEST_DISPUTE_READ_CERTIFICATE", Base.encode64(certificate))
  end

  defp assert_case(id, state, effect_version, acknowledged_version) do
    case_record = Ash.get!(PaystackDisputeCase, id, authorize?: false)
    true = case_record.state == state
    true = case_record.effect_version == effect_version
    true = case_record.acknowledged_version == acknowledged_version
    :ok
  end

  defp terminal_proof(current, receipt, outcome) do
    proof =
      NewYou.Proof.PlanPaymentObservation.produce(%{
        scope: :paystack_dispute_terminal_qualification,
        qualification: :controlled_terminal_fixture,
        outcome: outcome,
        payment_id: current.payment_id,
        dispute_id: current.dispute_id,
        receipt_id: receipt.id,
        source: receipt.source,
        provider_status: receipt.provider_status,
        resolution: receipt.resolution,
        component_scope: :payment,
        effect_version: current.effect_version,
        reconcile_version: current.reconcile_version
      })

    %{fields: proof.fields, signature: proof.signature}
  end
end

input = IO.gets("") |> Jason.decode!()
:ok = Sandbox.checkout(Repo, sandbox: false)

try do
  :ok = NewYou.Well195DisputeRestartProof.run(input)
after
  Sandbox.checkin(Repo)
end
