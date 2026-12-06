IO.puts("P815_STARTED")
alias Ecto.Adapters.SQL.Sandbox
alias NewYou.Repo
alias NewYou.Commerce.{PaystackDisputeCase, Purchase}

defmodule NewYou.Well195DisputeRestartProof do
  @moduledoc false

  alias NewYou.Commerce.PaystackDisputeCase
  require Ash.Query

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

      true = count >= 2
      current = Ash.get!(PaystackDisputeCase, id, authorize?: false)
      true = current.read_round == expected_round

      if expected_round < 6 do
        Ash.update!(current, %{}, action: :flag_terminal_disagreement, authorize?: false)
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

    Ash.update!(
      case_record,
      %{
        outcome: :restored,
        evidence_receipt_id: case_record.last_receipt_id,
        component_scope: :payment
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
end

input = IO.gets("") |> Jason.decode!()
:ok = Sandbox.checkout(Repo, sandbox: false)

try do
  :ok = NewYou.Well195DisputeRestartProof.run(input)
after
  Sandbox.checkin(Repo)
end
