alias NewYou.Repo
:test = Mix.env()
System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
:ok = NewYou.LocalConfig.verify_disposable_test!(NewYou.LocalConfig.repo(:test))
Mix.Task.run("ecto.migrate", ["--to", "20261216051839", "--quiet"])
Mix.Task.run("app.start")

Ecto.Adapters.SQL.Sandbox.unboxed_run(Repo, fn ->
  # Historical rows cannot use the current Ash schema before its columns exist.
  for {state, attempt} <- [
        {"held_unconsumed", "active"},
        {"suspended", "expired"},
        {"ended", nil}
      ] do
    %{rows: [[right, purchase, recipient]]} =
      Repo.query!(
        """
        INSERT INTO entitlements_plan_rights (purchase_id,payment_id,recipient_id,component,state)
        VALUES (uuid_generate_v7(),uuid_generate_v7(),uuid_generate_v7(),'assessment',$1)
        RETURNING id,purchase_id,recipient_id
        """,
        [state]
      )

    if attempt do
      Repo.query!(
        """
        INSERT INTO temperament_attempts
        (recipient_id,purchase_id,right_id,operation_id,author_id,candidate_id,locale,started_at,warning_at,deadline,state)
        VALUES ($1,$2,$3,uuid_generate_v7(),uuid_generate_v7(),uuid_generate_v7(),'af',now(),
                now()+interval '672 hours',now()+interval '720 hours',$4)
        """,
        [recipient, purchase, right, attempt]
      )
    end
  end

  read = fn ->
    Repo.query!("""
    SELECT r.id,r.purchase_id,r.payment_id,r.recipient_id,r.state,a.id,a.state,a.deadline,a.locale
    FROM entitlements_plan_rights r LEFT JOIN temperament_attempts a ON r.id=a.right_id ORDER BY r.id
    """).rows
  end

  prior = read.()
  version = 20_261_216_165_804
  [^version] = Ecto.Migrator.run(Repo, :up, to: version, log: false)
  ^prior = read.()

  [[0]] =
    Repo.query!("SELECT count(*) FROM entitlements_plan_rights WHERE claim_id IS NOT NULL").rows

  [[2]] =
    Repo.query!(
      "SELECT count(*) FROM temperament_attempts WHERE revision=0 AND answers='{}' AND claim_id IS NULL AND started_scoring_at IS NULL AND NOT recovery_required"
    ).rows

  Repo.query!("UPDATE temperament_attempts SET revision=1, feedback=true WHERE state='active'")

  try do
    Ecto.Migrator.down(Repo, version, NewYou.Repo.Migrations.Well341Progress, log: false)
    raise "lost progress"
  rescue
    error in Postgrex.Error ->
      %{code: :raise_exception, message: "retained Assessment progress requires forward recovery"} =
        error.postgres
  end

  ^prior = read.()
  recovery = 20_261_216_180_653
  [^recovery] = Ecto.Migrator.run(Repo, :up, to: recovery, log: false)
  ^prior = read.()

  [[1, true, nil]] =
    Repo.query!(
      "SELECT revision, feedback, last_edit FROM temperament_attempts WHERE state='active'"
    ).rows

  # MG-341-04: the second rollback must not destroy causal replay evidence.
  snapshot = fn ->
    %{
      versions: Repo.query!("SELECT version FROM schema_migrations ORDER BY version").rows,
      columns:
        Repo.query!("""
        SELECT column_name FROM information_schema.columns
        WHERE table_name='temperament_attempts' ORDER BY column_name
        """).rows,
      check:
        Repo.query!(
          "SELECT pg_get_constraintdef(oid) FROM pg_constraint WHERE conname='attempt_unclaimed'"
        ).rows,
      rights: read.(),
      attempts:
        Repo.query!("""
        SELECT id,state,revision,answers,feedback,last_edit,claim_id,started_scoring_at,
               recovery_required,deadline,right_id,purchase_id,locale
        FROM temperament_attempts ORDER BY id
        """).rows
    }
  end

  down = fn ->
    try do
      Ecto.Migrator.down(Repo, recovery, NewYou.Repo.Migrations.Well341ReplayRecovery, log: false)

      raise "lost causal replay evidence"
    rescue
      error in Postgrex.Error ->
        %{code: :raise_exception, message: "retained Assessment replay requires forward recovery"} =
          error.postgres

        :refused
    end
  end

  refused = fn ->
    before = snapshot.()
    :refused = down.()
    ^before = snapshot.()
    IO.puts("refused rollback preserved #{length(before.attempts)} attempts at #{recovery}")
  end

  # A concurrent uncommitted replay write. The guard must wait for it, then see it.
  parent = self()
  unwritten = snapshot.()

  writer =
    Task.async(fn ->
      Ecto.Adapters.SQL.Sandbox.unboxed_run(Repo, fn ->
        Repo.transaction(fn ->
          Repo.query!(
            "UPDATE temperament_attempts SET last_edit='answer:q1' WHERE state='active'"
          )

          send(parent, {:written, Repo.query!("SELECT pg_backend_pid()").rows})

          receive do
            :commit -> :ok
          after
            10_000 -> raise "writer timed out"
          end
        end)
      end)
    end)

  [[writer_pid]] =
    receive do
      {:written, rows} -> rows
    after
      5_000 -> raise "writer missing"
    end

  guard =
    Task.async(fn ->
      Ecto.Adapters.SQL.Sandbox.unboxed_run(Repo, fn ->
        send(parent, {:guard, Repo.query!("SELECT pg_backend_pid()").rows})
        down.()
      end)
    end)

  [[guard_pid]] =
    receive do
      {:guard, rows} -> rows
    after
      5_000 -> raise "guard missing"
    end

  true =
    Enum.any?(1..300, fn _ ->
      Process.sleep(10)

      # Ecto runs migration DDL on its own runner connection.
      Repo.query!(
        """
        SELECT count(*) FROM pg_stat_activity
        WHERE pid <> $2 AND $1::integer = ANY(pg_blocking_pids(pid)) AND query ~ 'temperament_attempts'
        """,
        [writer_pid, guard_pid]
      ).rows == [[1]]
    end)

  IO.puts("rollback guard waited for concurrent replay writer #{writer_pid}")
  send(writer.pid, :commit)
  {:ok, _} = Task.await(writer, 15_000)
  :refused = Task.await(guard, 15_000)

  written =
    update_in(unwritten.attempts, fn rows ->
      Enum.map(rows, fn
        [id, "active", r, an, fb, nil | rest] -> [id, "active", r, an, fb, "answer:q1" | rest]
        row -> row
      end)
    end)

  ^written = snapshot.()
  refused.()

  # A closed obligation without replay evidence is also incompatible.
  Repo.query!("UPDATE temperament_attempts SET last_edit=NULL")
  Repo.query!("UPDATE temperament_attempts SET state='closed' WHERE state='expired'")
  refused.()

  # Historical rows with unknown causal evidence remain safe to roll back.
  Repo.query!("UPDATE temperament_attempts SET state='expired' WHERE state='closed'")
  retained = snapshot.()

  Ecto.Migrator.down(Repo, recovery, NewYou.Repo.Migrations.Well341ReplayRecovery, log: false)

  [[0]] =
    Repo.query!("""
    SELECT count(*) FROM information_schema.columns
    WHERE table_name='temperament_attempts' AND column_name='last_edit'
    """).rows

  [] = Repo.query!("SELECT 1 FROM schema_migrations WHERE version=$1", [recovery]).rows
  ^prior = read.()

  [[1, true]] =
    Repo.query!("SELECT revision, feedback FROM temperament_attempts WHERE state='active'").rows

  [^recovery] = Ecto.Migrator.run(Repo, :up, to: recovery, log: false)
  ^retained = snapshot.()
  IO.puts("safe rollback and forward migration preserved unknown causal evidence")
end)

IO.puts("WELL-341 populated migration preserved original rights and attempt state")
