alias NewYou.Repo

:test = Mix.env()
System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
:ok = NewYou.LocalConfig.verify_disposable_test!(NewYou.LocalConfig.repo(:test))
[path] = Path.wildcard("priv/repo/migrations/*_well609_submission_owner.exs")
version = path |> Path.basename() |> String.split("_", parts: 2) |> hd() |> String.to_integer()

versions =
  Path.wildcard("priv/repo/migrations/*.exs")
  |> Enum.map(fn file ->
    file |> Path.basename() |> String.split("_", parts: 2) |> hd() |> String.to_integer()
  end)
  |> Enum.sort()

true = version in versions
^versions = Enum.uniq(versions)
prefix = Enum.filter(versions, &(&1 < version))
predecessor = List.last(prefix)
true = is_integer(predecessor)
expected = prefix ++ [version]
^expected = versions

Mix.Task.run("ecto.migrate", ["--to", Integer.to_string(predecessor), "--quiet"])
Mix.Task.run("app.start")

Ecto.Adapters.SQL.Sandbox.unboxed_run(Repo, fn ->
  migration = NewYou.Repo.Migrations.Well609SubmissionOwner

  applied = fn ->
    Repo.query!("SELECT version FROM schema_migrations ORDER BY version").rows
    |> List.flatten()
  end

  # Witness every actual checked-in migration before this exact transition,
  # not an earlier frozen predecessor that may omit a landed independent one.
  ^prefix = applied.()

  # Previous-version synthetic rows only, no source text or actual participant.
  Repo.query!("""
  INSERT INTO temperament_candidates (id,grant_id,grant_version,digest,author_id,version,subject)
  VALUES (uuid_generate_v7(),uuid_generate_v7(),1,repeat('a',64),uuid_generate_v7(),1,
  '{"source":"neutral-test-v1","version":1,"en":{},"af":{}}')
  """)

  Repo.query!("""
  INSERT INTO commerce_plan_purchases (operation_id,payer_id,recipient_id,price_version,amount_minor,currency)
  SELECT uuid_generate_v7(),subject,subject,'synthetic-plan-v1',39900,'ZAR'
  FROM (SELECT uuid_generate_v7() AS subject) t
  """)

  Repo.query!("""
  INSERT INTO commerce_assessment_admissions (purchase_id,recipient_id,state,resolved_at,resolution_id)
  SELECT id,recipient_id,'reconciled',now()-interval '1 hour',uuid_generate_v7()
  FROM commerce_plan_purchases
  """)

  Repo.query!("""
  INSERT INTO temperament_attempts
    (recipient_id,purchase_id,right_id,operation_id,author_id,candidate_id,locale,
     started_at,warning_at,deadline,state,claim_id,started_scoring_at,answers,revision)
  SELECT p.recipient_id,p.id,a.resolution_id,uuid_generate_v7(),c.author_id,c.id,'en',
    now(),now()+interval '672 hours',now()+interval '720 hours','active',uuid_generate_v7(),now(),'{"q1":"o1"}',1
  FROM commerce_plan_purchases p JOIN commerce_assessment_admissions a ON a.purchase_id=p.id
  CROSS JOIN temperament_candidates c
  """)

  previous = fn ->
    [
      Repo.query!(
        "SELECT id,answers,revision,started_at,deadline,claim_id,accepted_at FROM temperament_attempts"
      ).rows,
      Repo.query!(
        "SELECT purchase_id,recipient_id,state,resolved_at,resolution_id FROM commerce_assessment_admissions"
      ).rows
    ]
  end

  retained = previous.()
  [^version] = Ecto.Migrator.run(Repo, :up, to: version, log: false)
  ^expected = applied.()
  ^retained = previous.()

  [[1]] =
    Repo.query!("SELECT count(*) FROM temperament_attempts WHERE frozen_method_id IS NULL").rows

  [[1]] =
    Repo.query!(
      "SELECT count(*) FROM commerce_assessment_admissions WHERE ordinary_refund_cutoff_at IS NULL"
    ).rows

  :ok = Ecto.Migrator.down(Repo, version, migration, log: false)
  ^prefix = applied.()
  ^retained = previous.()
  [^version] = Ecto.Migrator.run(Repo, :up, to: version, log: false)
  ^expected = applied.()
  ^retained = previous.()

  rejected = fn sql ->
    {:error, %Postgrex.Error{postgres: %{code: :check_violation}}} = Repo.query(sql)
  end

  rejected.("UPDATE temperament_attempts SET frozen_method_id='neutral-test-v1'")
  rejected.("UPDATE commerce_assessment_admissions SET ordinary_refund_cutoff_at=now()")
  rejected.("UPDATE commerce_assessment_admissions SET resolved_at=now()")
  rejected.("UPDATE commerce_plan_purchases SET amount_minor=amount_minor+1")

  %{num_rows: 1} =
    Repo.query!("""
    UPDATE temperament_attempts SET accepted_at=started_scoring_at,submission_operation_id=uuid_generate_v7(),
      frozen_revision=revision,frozen_candidate_digest=repeat('a',64),frozen_method_id='neutral-test-v1',
      frozen_method_version=1,frozen_method_digest=repeat('b',64),frozen_source_digest=repeat('c',64)
    """)

  rejected.(
    "UPDATE commerce_assessment_admissions SET ordinary_refund_cutoff_at=now() + interval '2 hours'"
  )

  rejected.(
    "UPDATE commerce_assessment_admissions SET ordinary_refund_cutoff_at=(SELECT accepted_at FROM temperament_attempts),resolution_id=uuid_generate_v7()"
  )

  %{num_rows: 1} =
    Repo.query!("""
    UPDATE commerce_assessment_admissions a SET ordinary_refund_cutoff_at=t.accepted_at
    FROM temperament_attempts t WHERE a.purchase_id=t.purchase_id
    """)

  rejected.("UPDATE temperament_attempts SET frozen_method_digest=repeat('e',64)")
  rejected.("UPDATE commerce_assessment_admissions SET ordinary_refund_cutoff_at=NULL")

  insert = """
  INSERT INTO temperament_assessment_results
   (attempt_id,submission_operation_id,candidate_id,candidate_version,candidate_digest,
    method_id,method_version,method_digest,source_digest,locale,frozen_revision,accepted_at,projection)
  SELECT id,submission_operation_id,candidate_id,1,frozen_candidate_digest,
    frozen_method_id,frozen_method_version,frozen_method_digest,frozen_source_digest,locale,frozen_revision,
    accepted_at,'{"raw":{"a":1},"fractions":{"a":[1,1]},"rank_groups":[["a"]]}'
  FROM temperament_attempts
  """

  rejected.(
    String.replace(insert, "SELECT id,submission_operation_id,", "SELECT id,uuid_generate_v7(),")
  )

  %{num_rows: 1} = Repo.query!(insert)
  rejected.("UPDATE temperament_assessment_results SET projection=projection")

  # Refuse destructive schema downgrade even under stopped source runtime.
  try do
    Ecto.Migrator.down(Repo, version, migration, log: false)
    raise "populated downgrade unexpectedly succeeded"
  rescue
    e in Postgrex.Error ->
      true = String.contains?(Exception.message(e), "retained accepted assessment")
  end

  ^expected = applied.()
  [[1]] = Repo.query!("SELECT count(*) FROM temperament_assessment_results").rows
  %{num_rows: 1} = Repo.query!("DELETE FROM temperament_attempts")
  [[0]] = Repo.query!("SELECT count(*) FROM temperament_assessment_results").rows

  [[1]] =
    Repo.query!(
      "SELECT count(*) FROM commerce_assessment_admissions WHERE ordinary_refund_cutoff_at IS NOT NULL"
    ).rows

  rejected.(
    "UPDATE commerce_assessment_admissions SET ordinary_refund_cutoff_at=ordinary_refund_cutoff_at+interval '1 second'"
  )

  IO.puts(
    "WELL-609 populated forward/down/up preservation, provenance, immutability, cascade and protected downgrade PASS"
  )
end)
