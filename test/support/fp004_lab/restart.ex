defmodule NewYou.FP004Lab.Restart do
  @moduledoc false
  require Ash.Query

  def observe_work_receipt do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
    alias NewYou.FP004Lab.{Protocol, WorkReceiptProof}
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(NewYou.Repo, sandbox: false)

    [decision_id, id] = IO.gets("") |> Jason.decode!()

    # Independent fixture read, not a Work API or a scope decision.
    source =
      Protocol.Impact
      |> Ash.Query.filter(id == ^id and decision_id == ^decision_id)
      |> Ash.Query.select([:id, :decision_id])
      |> Ash.read_one(authorize?: false)

    {:ok, :fixture_receipt_present} = WorkReceiptProof.observe({decision_id, id}, source)
  catch
    _, _ -> System.halt(1)
  end

  def form do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(NewYou.Repo, sandbox: false)

    %{"subject" => subject, "credentials" => creds, "op" => op, "basis" => basis, "id" => id} =
      IO.gets("") |> Jason.decode!()

    credentials = %{session: creds["session"], purpose: creds["purpose"], right: creds["right"]}

    replay = fn actor ->
      NewYou.FP004Lab.IntakeBrowserDraft.save(subject, actor, op, "negative", basis)
    end

    {:error, :denied} = replay.(%{credentials | session: Ecto.UUID.generate()})
    {:ok, [%{id: ^id} = event]} = NewYou.FP004Lab.history(subject, credentials)
    {:ok, ^event} = replay.(credentials)
  catch
    _, _ -> System.halt(1)
  end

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

    %{
      "subject" => subject,
      "credentials" => creds,
      "id" => id,
      "input" => attrs,
      "session_ref" => session_ref,
      "recorded_at" => recorded_at
    } =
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

    {:ok, [trigger, old, rival, reopened, committed]} = FP004Lab.history(subject, credentials)
    true = old.activation_id == trigger.id and old.value == "present"
    true = reopened.parent_id == rival.id
    %{kind: :retraction, value: nil, id: ^active} = reopened

    %{
      id: ^id,
      activation_id: ^active,
      reviewed_generation: 1,
      session_ref: ^session_ref,
      version: 5
    } = committed

    true = DateTime.to_iso8601(committed.recorded_at) == recorded_at

    {:ok,
     %{
       activation_id: ^active,
       version: 5,
       status: :partial,
       fields: %{conditional_detail: "negative"}
     }} = FP004Lab.progress(subject, credentials, :standard)

    {:ok, ^committed} = FP004Lab.save_intake(subject, credentials, input)

    {:error, :invalid_lineage} =
      FP004Lab.save_intake(subject, credentials, %{
        input
        | activation_id: trigger.id,
          operation_id: Ecto.UUID.generate()
      })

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
