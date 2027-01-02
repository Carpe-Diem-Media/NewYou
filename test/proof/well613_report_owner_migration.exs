alias NewYou.Repo
alias NewYou.Content.AssessmentInterpretationPackage

:test = Mix.env()
System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
:ok = NewYou.LocalConfig.verify_disposable_test!(NewYou.LocalConfig.repo(:test))
[path] = Path.wildcard("priv/repo/migrations/*_well613_report_owner.exs")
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
  migration = NewYou.Repo.Migrations.Well613ReportOwner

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

  snapshot = fn -> Repo.query!("SELECT * FROM temperament_assessment_results").rows end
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
  rejected.("UPDATE temperament_assessment_reports SET sections=sections", [])

  try do
    Ecto.Migrator.down(Repo, version, migration, log: false)
    raise "populated report downgrade unexpectedly succeeded"
  rescue
    e in Postgrex.Error ->
      true = String.contains?(Exception.message(e), "retained assessment interpretation")
  end

  %{num_rows: 1} = Repo.query!("DELETE FROM temperament_attempts")
  [[0]] = Repo.query!("SELECT count(*) FROM temperament_assessment_reports").rows
  [[1]] = Repo.query!("SELECT count(*) FROM content_assessment_interpretations").rows

  ^expected = applied.()

  IO.puts(
    "WELL-613 populated previous-result up/down/up, exact approval/locale/section/report provenance and protected downgrade PASS"
  )
end)
