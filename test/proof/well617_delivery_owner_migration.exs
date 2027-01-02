alias NewYou.Repo
alias NewYou.Content.AssessmentInterpretationPackage

:test = Mix.env()
System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
:ok = NewYou.LocalConfig.verify_disposable_test!(NewYou.LocalConfig.repo(:test))
[path] = Path.wildcard("priv/repo/migrations/*_well617_delivery_owner.exs")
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
  migration = NewYou.Repo.Migrations.Well617DeliveryOwner

  applied = fn ->
    Repo.query!("SELECT version FROM schema_migrations ORDER BY version").rows
    |> List.flatten()
  end

  ^prefix = applied.()

  # Synthetic old-schema result, no actual participant or private source.
  Repo.query!("""
  INSERT INTO temperament_candidates(id,grant_id,grant_version,digest,author_id,version,subject)
  VALUES(uuid_generate_v7(),uuid_generate_v7(),1,repeat('a',64),uuid_generate_v7(),1,
    '{"source":"neutral-test-v1","version":1,"en":{},"af":{}}')
  """)

  Repo.query!("""
  INSERT INTO temperament_attempts
    (recipient_id,purchase_id,right_id,operation_id,author_id,candidate_id,locale,
     started_at,warning_at,deadline,state,claim_id,started_scoring_at,answers,revision,
     accepted_at,submission_operation_id,frozen_revision,frozen_candidate_digest,
     frozen_method_id,frozen_method_version,frozen_method_digest,frozen_source_digest)
  SELECT uuid_generate_v7(),uuid_generate_v7(),uuid_generate_v7(),uuid_generate_v7(),c.author_id,c.id,'en',
    now(),now()+interval '672 hours',now()+interval '720 hours','active',uuid_generate_v7(),now(),'{"q1":"o1"}',1,
    now(),uuid_generate_v7(),1,c.digest,'neutral-test-v1',1,repeat('b',64),repeat('c',64)
  FROM temperament_candidates c
  """)

  Repo.query!("""
  INSERT INTO temperament_assessment_results
   (attempt_id,submission_operation_id,candidate_id,candidate_version,candidate_digest,method_id,method_version,
    method_digest,source_digest,locale,frozen_revision,accepted_at,projection)
  SELECT id,submission_operation_id,candidate_id,1,frozen_candidate_digest,frozen_method_id,
    frozen_method_version,frozen_method_digest,frozen_source_digest,locale,frozen_revision,accepted_at,
    '{"raw":{"a":1,"b":0,"c":0,"d":0},"fractions":{"a":[1,1],"b":[0,1],"c":[0,1],"d":[0,1]},"rank_groups":[["a"],["b","c","d"]]}'
  FROM temperament_attempts
  """)

  package = AssessmentInterpretationPackage.neutral()
  digest = AssessmentInterpretationPackage.digest(package)
  [[author_id]] = Repo.query!("SELECT author_id FROM temperament_candidates").rows
  scopes = ~w(methodology content en af editorial)

  bindings =
    Map.new(scopes ++ ["publish"], fn scope ->
      {scope,
       %{
         "actor_id" => Ecto.UUID.generate(),
         "author_id" => Ecto.UUID.load!(author_id),
         "grant_id" => Ecto.UUID.generate(),
         "grant_version" => 1,
         "scope" => scope
       }}
    end)

  [[interpretation_id]] =
    Repo.query!(
      """
      INSERT INTO content_assessment_interpretations(id,author_id,grant_id,grant_version,candidate_id,candidate_version,
        candidate_digest,method_id,method_version,method_digest,version,digest,package,authority_receipt_digest,authority_bindings)
      SELECT uuid_generate_v7(),author_id,grant_id,grant_version,id,version,digest,'neutral-test-v1',1,repeat('b',64),1,$1,$2,repeat('d',64),$3
      FROM temperament_candidates RETURNING id
      """,
      [digest, package, bindings]
    ).rows

  rejected = fn query, params ->
    {:error, %Postgrex.Error{postgres: %{code: :check_violation}}} = Repo.query(query, params)
  end

  rejected.("UPDATE content_assessment_interpretations SET version=2", [])

  reviews =
    Map.new(scopes, fn scope ->
      [[id, actor, grant]] =
        Repo.query!(
          """
          INSERT INTO content_assessment_interpretation_reviews(id,actor_id,author_id,grant_id,grant_version,digest,scope,interpretation_id)
          SELECT uuid_generate_v7(),$3,author_id,$4,1,digest,$2,id
          FROM content_assessment_interpretations WHERE id=$1 RETURNING id,actor_id,grant_id
          """,
          [
            interpretation_id,
            scope,
            Ecto.UUID.dump!(bindings[scope]["actor_id"]),
            Ecto.UUID.dump!(bindings[scope]["grant_id"])
          ]
        ).rows

      Repo.query!(
        "INSERT INTO content_assessment_interpretation_approvals(review_id) VALUES($1)",
        [id]
      )

      for stage <- ["reviewed", "approved"],
          do:
            Repo.query!(
              "INSERT INTO audit_candidate_events(review_id,actor_id,grant_id,stage) VALUES($1,$2,$3,$4)",
              [id, actor, grant, stage]
            )

      {scope, Ecto.UUID.load!(id)}
    end)

  [[result_id, projection]] =
    Repo.query!("SELECT id,projection FROM temperament_assessment_results").rows

  id = Ecto.UUID.load!(interpretation_id)
  source = package["en"]

  section_refs =
    Map.new(source["sections"], fn {key, section} ->
      {key,
       %{
         "text" => section["text"],
         "reference" => %{
           "id" => id <> "/en/" <> key,
           "digest" => section["digest"],
           "locale" => "en",
           "language_version" => source["language_version"],
           "interpretation_content_version" => id <> "/1"
         }
       }}
    end)

  sections =
    Map.merge(section_refs, %{
      "primary_temperament" => %{"state" => "resolved", "axis" => "a"},
      "secondary_temperament" => %{"state" => "unresolved"},
      "exact_score_breakdown" => projection
    })

  insert = """
  INSERT INTO temperament_assessment_reports(result_id,interpretation_id,interpretation_digest,language_version,language_digest,
    source_digest,locale,generated_on,sections)
  VALUES($1,$2,$3,$4,$5,repeat('c',64),'en',current_date,$6)
  """

  params = [
    result_id,
    interpretation_id,
    digest,
    source["language_version"],
    source["digest"],
    sections
  ]

  rejected.(insert, params)

  Repo.query!(
    """
    INSERT INTO content_assessment_interpretation_publications(author_id,actor_id,grant_id,grant_version,digest,reviews,stage,interpretation_id)
    SELECT author_id,$3,$4,1,digest,$2,'published',id
    FROM content_assessment_interpretations WHERE id=$1
    """,
    [
      interpretation_id,
      reviews,
      Ecto.UUID.dump!(bindings["publish"]["actor_id"]),
      Ecto.UUID.dump!(bindings["publish"]["grant_id"])
    ]
  )

  rejected.(insert, List.replace_at(params, 4, String.duplicate("f", 64)))
  rejected.(insert, List.replace_at(params, 5, put_in(sections["strengths"]["text"], "invalid")))
  rejected.(insert, List.replace_at(params, 5, Map.delete(sections, "faith_reflection")))

  rejected.(
    insert,
    List.replace_at(
      params,
      5,
      put_in(sections["secondary_temperament"], %{"state" => "resolved", "axis" => "b"})
    )
  )

  %{num_rows: 1} = Repo.query!(insert, params)

  Repo.query!("""
  INSERT INTO entitlements_plan_rights(id,purchase_id,payment_id,recipient_id,component,state,claim_id)
  SELECT right_id,purchase_id,uuid_generate_v7(),recipient_id,'assessment','held_unconsumed',claim_id
  FROM temperament_attempts
  """)

  snapshot = fn ->
    [
      Repo.query!(
        "SELECT id,state,claim_id,answers,frozen_method_digest,accepted_at FROM temperament_attempts"
      ).rows,
      Repo.query!(
        "SELECT id,state,claim_id,recipient_id,purchase_id,payment_id FROM entitlements_plan_rights"
      ).rows,
      Repo.query!("SELECT * FROM temperament_assessment_reports").rows
    ]
  end

  retained = snapshot.()
  [^version] = Ecto.Migrator.run(Repo, :up, to: version, log: false)
  ^expected = applied.()
  ^retained = snapshot.()
  :ok = Ecto.Migrator.down(Repo, version, migration, log: false)
  ^prefix = applied.()
  ^retained = snapshot.()
  [^version] = Ecto.Migrator.run(Repo, :up, to: version, log: false)
  ^expected = applied.()
  ^retained = snapshot.()

  rejected.(
    "UPDATE entitlements_plan_rights SET state='consumed',consumed_delivery_id=uuid_generate_v7(),consumed_at=now()",
    []
  )

  rejected.(
    "UPDATE temperament_attempts SET state='delivered',delivery_id=uuid_generate_v7()",
    []
  )

  rejected.(
    """
    INSERT INTO temperament_assessment_delivery_history(id,recipient_id,purchase_id,right_id,claim_id,successful_at,authority_receipt_digest)
    SELECT uuid_generate_v7(),recipient_id,purchase_id,right_id,claim_id,now(),repeat('d',64) FROM temperament_attempts
    """,
    []
  )

  availability = """
  INSERT INTO temperament_assessment_availabilities
    (id,attempt_id,report_id,recipient_id,purchase_id,right_id,claim_id,operation_id,successful_at,authority_receipt_digest)
  SELECT uuid_generate_v7(),a.id,p.id,a.recipient_id,a.purchase_id,a.right_id,a.claim_id,uuid_generate_v7(),now(),repeat('d',64)
  FROM temperament_attempts a JOIN temperament_assessment_results r ON r.attempt_id=a.id
  JOIN temperament_assessment_reports p ON p.result_id=r.id
  RETURNING id
  """

  # Actual deferred COMMIT must reject an incomplete partial availability.
  try do
    Repo.transaction(fn -> Repo.query!(availability) end)
    raise "partial availability committed"
  rescue
    e in Postgrex.Error ->
      true = String.contains?(Exception.message(e), "committed availability requires exact")
  end

  [[0]] = Repo.query!("SELECT count(*) FROM temperament_assessment_availabilities").rows
  ^retained = snapshot.()

  {:ok, delivery_id} =
    Repo.transaction(fn ->
      [[id]] = Repo.query!(availability).rows

      Repo.query!(
        """
        INSERT INTO temperament_assessment_delivery_history(id,recipient_id,purchase_id,right_id,claim_id,successful_at,authority_receipt_digest)
        SELECT id,recipient_id,purchase_id,right_id,claim_id,successful_at,authority_receipt_digest
        FROM temperament_assessment_availabilities WHERE id=$1
        """,
        [id]
      )

      Repo.query!(
        """
        UPDATE entitlements_plan_rights e SET state='consumed',consumed_delivery_id=h.id,consumed_at=h.successful_at
        FROM temperament_assessment_delivery_history h WHERE h.id=$1 AND h.right_id=e.id
        """,
        [id]
      )

      Repo.query!(
        """
        UPDATE temperament_attempts t SET state='delivered',delivery_id=a.id
        FROM temperament_assessment_availabilities a WHERE a.id=$1 AND a.attempt_id=t.id
        """,
        [id]
      )

      id
    end)

  [[^delivery_id]] = Repo.query!("SELECT consumed_delivery_id FROM entitlements_plan_rights").rows
  [[^delivery_id]] = Repo.query!("SELECT delivery_id FROM temperament_attempts").rows
  rejected.("UPDATE entitlements_plan_rights SET state='held_unconsumed'", [])
  rejected.("UPDATE entitlements_plan_rights SET consumed_at=consumed_at+interval '1 second'", [])
  rejected.("UPDATE temperament_attempts SET state='active',delivery_id=NULL", [])
  rejected.("UPDATE temperament_assessment_delivery_history SET successful_at=now()", [])
  Repo.query!("UPDATE entitlements_plan_rights SET state='suspended'")
  Repo.query!("UPDATE entitlements_plan_rights SET state='consumed'")
  Repo.query!("UPDATE entitlements_plan_rights SET state='ended'")
  rejected.("UPDATE entitlements_plan_rights SET state='consumed'", [])

  try do
    Ecto.Migrator.down(Repo, version, migration, log: false)
    raise "populated delivery downgrade unexpectedly succeeded"
  rescue
    e in Postgrex.Error ->
      true = String.contains?(Exception.message(e), "retained native assessment delivery")
  end

  Repo.query!("DELETE FROM temperament_attempts")
  [[0]] = Repo.query!("SELECT count(*) FROM temperament_assessment_availabilities").rows
  [[0]] = Repo.query!("SELECT count(*) FROM temperament_assessment_reports").rows
  [[^delivery_id]] = Repo.query!("SELECT id FROM temperament_assessment_delivery_history").rows
  [[^delivery_id]] = Repo.query!("SELECT consumed_delivery_id FROM entitlements_plan_rights").rows

  IO.puts(
    "WELL-617 populated previous owner state up/down/up, deferred all-or-nothing availability, exact consumption and retained history PASS"
  )
end)
