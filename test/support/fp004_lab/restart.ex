defmodule NewYou.FP004Lab.Restart do
  @moduledoc false
  def check do
    # Only a private pipe carries the disposable fixture identities.
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
    alias NewYou.FP004Lab
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(NewYou.Repo, sandbox: false)

    %{
      "live" => live,
      "suppressed" => suppressed,
      "stale" => stale,
      "id" => id,
      "second" => second,
      "recorded_at" => recorded_at,
      "session_ref" => session_ref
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

    {{:ok, [first, %{id: ^second, value: "synthetic-b", version: 2}]}, {:ok, replay}} =
      operation.(live)

    %{
      id: ^id,
      value: "synthetic-a",
      version: 1,
      reviewed_generation: 1,
      session_ref: ^session_ref
    } = first

    true = DateTime.to_iso8601(first.recorded_at) == recorded_at
    true = first == replay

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

  def recovery do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
    alias NewYou.FP004Lab
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(NewYou.Repo, sandbox: false)
    [subject, owner, stale, latest, blocked, other_owner, denied] = IO.gets("") |> Jason.decode!()
    {:error, :denied} = FP004Lab.recover(subject, owner, stale)
    {:ok, _} = FP004Lab.recover(subject, owner, latest)
    {:error, :denied} = FP004Lab.recover(subject, owner, latest)
    {:error, :denied} = FP004Lab.recover(blocked, other_owner, denied)
    {:error, :denied} = FP004Lab.recovery_receipt(blocked, other_owner, true)
  end
end
