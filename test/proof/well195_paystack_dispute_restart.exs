IO.puts("P815_STARTED")
alias Ecto.Adapters.SQL.Sandbox
alias NewYou.Repo
alias NewYou.Commerce.PaystackDisputeCase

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
    IO.puts("WELL195_COMPLETED")
    :ok
  end

  def run(%{"case_id" => id, "port" => port, "certificate" => encoded}) do
    certificate = Base.decode64!(encoded)
    assert_case(id, :contested, 1, 1)

    System.put_env("NEW_YOU_PAYSTACK_TEST_DISPUTE_READ_ID", id)
    System.put_env("NEW_YOU_PAYSTACK_TEST_DISPUTE_READ_PORT", Integer.to_string(port))
    System.put_env("NEW_YOU_PAYSTACK_TEST_DISPUTE_READ_CERTIFICATE", Base.encode64(certificate))

    %{success: read_count, failure: 0, discard: 0, queues_not_drained: []} =
      AshOban.Test.schedule_and_run_triggers({PaystackDisputeCase, :read_due})

    true = read_count >= 1
    assert_case(id, :unresolved, 1, 1)

    case_record = Ash.get!(PaystackDisputeCase, id, authorize?: false)

    Ash.update!(case_record, %{outcome: :restored},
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

  defp assert_case(id, state, effect_version, acknowledged_version \\ 0) do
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
