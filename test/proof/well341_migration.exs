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
end)

IO.puts("WELL-341 populated migration preserved original rights and attempt state")
