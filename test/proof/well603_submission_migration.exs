alias NewYou.Repo

:test = Mix.env()
System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
:ok = NewYou.LocalConfig.verify_disposable_test!(NewYou.LocalConfig.repo(:test))
Mix.Task.run("ecto.migrate", ["--to", "20261230044322", "--quiet"])
Mix.Task.run("app.start")

Ecto.Adapters.SQL.Sandbox.unboxed_run(Repo, fn ->
  # Historical rows are intentionally inserted under their actual earlier
  # schema. SQL is a migration witness only; it is not a Domain write path.
  for {state, held} <- [{"active", false}, {"active", true}, {"expired", false}] do
    Repo.query!(
      """
      INSERT INTO temperament_attempts
        (recipient_id,purchase_id,right_id,operation_id,author_id,candidate_id,locale,
         started_at,warning_at,deadline,state,claim_id,started_scoring_at,answers,revision,recovery_required)
      VALUES (uuid_generate_v7(),uuid_generate_v7(),uuid_generate_v7(),uuid_generate_v7(),
              uuid_generate_v7(),uuid_generate_v7(),'af',now(),now()+interval '672 hours',
              now()+interval '720 hours',$1,uuid_generate_v7(),now(),'{"q1":"o1"}',1,$2)
      """,
      [state, held]
    )
  end

  prior = fn ->
    Repo.query!("""
    SELECT id,recipient_id,purchase_id,right_id,operation_id,author_id,candidate_id,
           locale,started_at,warning_at,deadline,state,claim_id,started_scoring_at,
           answers,revision,recovery_required FROM temperament_attempts ORDER BY id
    """).rows
  end

  retained = prior.()
  version = 20_270_102_051_857
  migration = NewYou.Repo.Migrations.Well603SubmissionStorage

  [^version] = Ecto.Migrator.run(Repo, :up, to: version, log: false)
  ^retained = prior.()

  [[3]] =
    Repo.query!("""
    SELECT count(*) FROM temperament_attempts WHERE accepted_at IS NULL
      AND submission_operation_id IS NULL AND frozen_revision IS NULL
      AND frozen_candidate_digest IS NULL
    """).rows

  :ok = Ecto.Migrator.down(Repo, version, migration, log: false)
  ^retained = prior.()
  [^version] = Ecto.Migrator.run(Repo, :up, to: version, log: false)
  ^retained = prior.()

  rejected = fn sql, expected ->
    {:error, %Postgrex.Error{postgres: %{code: ^expected}}} = Repo.query(sql)
  end

  rejected.(
    "UPDATE temperament_attempts SET accepted_at=started_scoring_at WHERE state='active' AND NOT recovery_required",
    :check_violation
  )

  rejected.(
    """
    UPDATE temperament_attempts SET accepted_at=deadline, submission_operation_id=uuid_generate_v7(),
      frozen_revision=revision, frozen_candidate_digest=repeat('a', 64)
    WHERE state='active' AND NOT recovery_required
    """,
    :check_violation
  )

  rejected.(
    """
    UPDATE temperament_attempts SET accepted_at=started_scoring_at,
      submission_operation_id=uuid_generate_v7(), frozen_revision=revision, frozen_candidate_digest=repeat('a',64)
    WHERE recovery_required
    """,
    :check_violation
  )

  %{num_rows: 1} =
    Repo.query!("""
    UPDATE temperament_attempts SET accepted_at=started_scoring_at,
      submission_operation_id=uuid_generate_v7(), frozen_revision=revision, frozen_candidate_digest=repeat('a',64)
    WHERE state='active' AND NOT recovery_required
    """)

  # Create a second compatible old row carrying the same historical claim.
  # The accepted-claim partial unique index rejects a duplicate frozen tuple.
  Repo.query!("""
  INSERT INTO temperament_attempts
    (recipient_id,purchase_id,right_id,operation_id,author_id,candidate_id,locale,
     started_at,warning_at,deadline,state,claim_id,started_scoring_at,answers,revision)
  SELECT uuid_generate_v7(),purchase_id,right_id,uuid_generate_v7(),author_id,candidate_id,
    locale,started_at,warning_at,deadline,'active',claim_id,started_scoring_at,answers,revision
  FROM temperament_attempts WHERE accepted_at IS NOT NULL
  """)

  rejected.(
    """
    UPDATE temperament_attempts SET accepted_at=started_scoring_at,
      submission_operation_id=uuid_generate_v7(), frozen_revision=revision, frozen_candidate_digest=repeat('a',64)
    WHERE state='active' AND NOT recovery_required AND accepted_at IS NULL
    """,
    :unique_violation
  )

  [[operation_index]] =
    Repo.query!("""
    SELECT indexdef FROM pg_indexes WHERE tablename='temperament_attempts'
      AND indexdef LIKE '%(recipient_id, submission_operation_id)%'
    """).rows

  true = String.contains?(operation_index, "UNIQUE INDEX")
  true = String.contains?(operation_index, "submission_operation_id IS NOT NULL")

  # No destructive rollback of accepted input provenance, even if the
  # caller believes this is only storage preparation.
  snapshot = fn ->
    %{
      rows: Repo.query!("SELECT * FROM temperament_attempts ORDER BY id").rows,
      version: Repo.query!("SELECT version FROM schema_migrations ORDER BY version").rows
    }
  end

  before = snapshot.()

  try do
    Ecto.Migrator.down(Repo, version, migration, log: false)
    raise "lost frozen submission provenance"
  rescue
    error in Postgrex.Error ->
      %{
        code: :raise_exception,
        message: "retained Assessment submission requires forward recovery"
      } =
        error.postgres
  end

  ^before = snapshot.()
end)

IO.puts(
  "WELL-603 PostgreSQL populated migration, all-or-none constraints, claim uniqueness and protected rollback passed"
)
