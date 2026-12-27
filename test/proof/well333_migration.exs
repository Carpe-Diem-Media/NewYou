alias NewYou.{Repo, Temperament}
alias NewYou.Proof.P805
alias NewYou.Audit.AssessmentDisclosure
import NewYou.CandidateFixtures
require Ash.Query

:test = Mix.env()
System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
:ok = NewYou.LocalConfig.verify_disposable_test!(NewYou.LocalConfig.repo(:test))
Mix.Task.run("ecto.migrate", ["--to", "20261214185802", "--quiet"])
Mix.Task.run("app.start")

P805.with_credential_fixture(fn ->
  f = with_publisher(parties())
  c = approved(f, package())
  {:ok, ^c} = Temperament.publish_candidate(f.publisher, c)
  version = 20_261_215_110_512
  [^version] = Ecto.Migrator.run(Repo, :up, to: version, log: false)
  {:ok, %{binding: ^c}} = Temperament.eligible_version(f.author.id, "en")
  access = Map.put(f.publisher, :scope, :publish)

  {:ok, %{payload: %{locale: "af"}}} =
    Temperament.Operator.read(access, Map.delete(c, :reviews), "af", :preview)

  query = Ash.Query.filter(AssessmentDisclosure, candidate_id == ^c.id)
  [event] = Ash.read!(query, authorize?: false)

  outcomes = 20_261_215_125_918
  [^outcomes] = Ecto.Migrator.run(Repo, :up, to: outcomes, log: false)
  {:ok, [id]} = NewYou.Audit.pending_assessment_disclosures(c.id)
  true = id == event.id
  {:ok, settled} = NewYou.Audit.settle_assessment_disclosure(id, :unknown)
  {:ok, ^settled} = NewYou.Audit.settle_assessment_disclosure(id, :unknown)
  {:ok, []} = NewYou.Audit.pending_assessment_disclosures(c.id)

  try do
    Ecto.Migrator.down(Repo, outcomes, NewYou.Repo.Migrations.Well333DisclosureOutcomes,
      log: false
    )

    raise "rollback erased disclosure outcomes"
  rescue
    e in Postgrex.Error ->
      %{code: :raise_exception, message: "retained disclosure outcomes require forward recovery"} =
        e.postgres
  end

  true = outcomes in Ecto.Migrator.migrated_versions(Repo)
  {:ok, ^settled} = NewYou.Audit.settle_assessment_disclosure(id, :unknown)

  attrs =
    Map.take(event, [
      :candidate_id,
      :author_id,
      :grant_id,
      :grant_version,
      :actor_id,
      :locale,
      :field_set,
      :digest
    ])

  {:error, _} =
    Ash.create(AssessmentDisclosure, %{attrs | digest: String.duplicate("0", 64)},
      action: :admit,
      authorize?: false
    )

  try do
    Ecto.Migrator.down(Repo, version, NewYou.Repo.Migrations.Well333AssessmentDisclosures,
      log: false
    )

    raise "rollback erased disclosure evidence"
  rescue
    e in Postgrex.Error ->
      %{code: :raise_exception, message: "retained disclosure evidence requires forward recovery"} =
        e.postgres
  end

  true = version in Ecto.Migrator.migrated_versions(Repo)
  [^event] = Ash.read!(query, authorize?: false)
  {:ok, ^c} = Temperament.publish_candidate(f.publisher, c)
end)

IO.puts("WELL-333 populated migration, admission, binding and guarded rollback PASS")
