defmodule NewYou.FP004Lab.Restart do
  @moduledoc false
  def check_protocol do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
    alias NewYou.FP004Lab.Protocol
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(NewYou.Repo, sandbox: false)
    {:ok, %{state: :pending, id: id}} = Protocol.Audit.obligation(:scope_reverse, 2)
    {:error, :denied} = Protocol.evaluate(:scope_reverse, :owner_reverse, 2, :a, :not_requested)
    {:ok, %{obligation_id: ^id, event: :withdrawn}} = Protocol.Audit.reconcile(:scope_reverse, 2)
    IO.puts("FP004_WITHDRAWAL_RESTART_OK")
  end

  def check_export do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
    alias NewYou.FP004Lab
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(NewYou.Repo, sandbox: false)

    %{
      "subject" => subject,
      "owner" => owner,
      "id" => id,
      "credentials" => creds,
      "token" => token
    } = IO.gets("") |> Jason.decode!()

    credentials = %{session: creds["session"], purpose: creds["purpose"], right: creds["right"]}
    {:error, :denied} = FP004Lab.export_release(subject, owner, credentials, id, token)

    %{state: :released, capability_digest: nil, projection_digest: nil} =
      Ash.get!(FP004Lab.ExportRequest, id, authorize?: false)

    IO.puts("FP004_EXPORT_RESTART_OK")
  end

  def check do
    # Only a private pipe carries the two disposable fixture identities.
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
    alias NewYou.FP004Lab
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(NewYou.Repo, sandbox: false)

    %{
      "live" => live,
      "suppressed" => suppressed,
      "stale" => stale,
      "id" => id,
      "second" => second
    } = IO.gets("") |> Jason.decode!()

    operation = fn row ->
      %{"session" => session, "right" => right, "purpose" => purpose} = row["credentials"]
      {:ok, time, 0} = DateTime.from_iso8601(row["input"]["effective_at"])
      credentials = %{session: session, right: right, purpose: purpose}

      input = %{
        operation_id: row["input"]["operation_id"],
        effective_at: time,
        kind: :observation,
        value: row["input"]["value"]
      }

      {FP004Lab.history(row["subject"], credentials),
       FP004Lab.write(row["subject"], credentials, input)}
    end

    {{:ok, [%{id: ^id, value: "synthetic-a"}, %{id: ^second, value: "synthetic-b"}]},
     {:ok, %{id: ^id}}} = operation.(live)

    {{:error, :denied}, {:error, :denied}} = operation.(stale)
    {{:error, :denied}, {:error, :denied}} = operation.(suppressed)
    IO.puts("FP004_RESTART_OK")
  end
end
