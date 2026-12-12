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
      "expected" => expected,
      "token" => token
    } = IO.gets("") |> Jason.decode!()

    credentials = %{session: creds["session"], purpose: creds["purpose"], right: creds["right"]}
    {:error, :denied} = FP004Lab.export_release(subject, owner, credentials, id, token)

    state = Map.fetch!(%{"released" => :released, "revoked" => :revoked}, expected)

    %{state: ^state, capability_digest: nil, projection_digest: nil} =
      Ash.get!(FP004Lab.ExportRequest, id, authorize?: false)

    IO.puts("FP004_EXPORT_RESTART_OK")
  catch
    _, _ ->
      # Never format a failed match containing the pipe input or a projection.
      IO.puts(:stderr, "FP004_EXPORT_RESTART_FAILED")
      System.halt(1)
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

  def intake do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
    alias NewYou.FP004Lab
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(NewYou.Repo, sandbox: false)

    %{"subject" => subject, "credentials" => creds, "id" => id, "input" => attrs} =
      IO.gets("") |> Jason.decode!()

    credentials = %{session: creds["session"], right: creds["right"], purpose: creds["purpose"]}
    {:ok, at, 0} = DateTime.from_iso8601(attrs["effective_at"])
    active = attrs["activation_id"]

    input = %{
      operation_id: attrs["operation_id"],
      effective_at: at,
      field: :conditional_detail,
      kind: :observation,
      activation_id: active,
      value: attrs["value"]
    }

    {:ok, [%{id: ^active}, %{id: ^id, activation_id: ^active}]} =
      FP004Lab.history(subject, credentials)

    {:ok,
     %{
       activation_id: ^active,
       version: 2,
       status: :partial,
       fields: %{conditional_detail: "negative"}
     }} = FP004Lab.progress(subject, credentials, :standard)

    {:ok, %{id: ^id}} = FP004Lab.save_intake(subject, credentials, input)

    {:error, :replay_mismatch} =
      FP004Lab.save_intake(subject, credentials, %{input | value: "present"})
  end
end
