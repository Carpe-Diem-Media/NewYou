# Run only via the disposable TEST wrapper. Preserve a committed pre-WELL-328
# grant across the actual migration that replaces the role and scope checks.
alias NewYou.Identity.IdentityGrant
alias NewYou.Proof.{P805, P813HoldFixture}
alias NewYou.Repo

:test = Mix.env()
System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
:ok = NewYou.LocalConfig.verify_disposable_test!(NewYou.LocalConfig.repo(:test))
Mix.Task.run("ecto.migrate", ["--to", "20261214125109", "--quiet"])
Mix.Task.run("app.start")

refuse_down = fn version, migration ->
  try do
    Ecto.Migrator.down(Repo, version, migration, log: false)
    raise "retained history did not prevent rollback"
  rescue
    e in Postgrex.Error ->
      %{code: :raise_exception, message: "retained candidate evidence requires forward recovery"} =
        e.postgres
  end

  true = version in Ecto.Migrator.migrated_versions(Repo)
end

P805.with_credential_fixture(fn ->
  actor = P813HoldFixture.factor_member()
  target = P813HoldFixture.factor_member()
  signer = P813HoldFixture.member()
  grant = P813HoldFixture.grant(actor, target, signer, :identity_lookup)

  read = fn ->
    Ash.get!(IdentityGrant, grant.id, authorize?: false)
    |> Map.take(Ash.Resource.Info.attributes(IdentityGrant) |> Enum.map(& &1.name))
  end

  before = read.()
  [20_261_214_142_216] = Ecto.Migrator.run(Repo, :up, to: 20_261_214_142_216, log: false)
  ^before = read.()
  {:ok, :ok} = P813HoldFixture.step_up(actor, :assessment_review)
  author = NewYou.CandidateFixtures.access(actor, actor, signer, :author)
  subject = NewYou.CandidateFixtures.package()
  id = Ecto.UUID.generate()
  {:ok, %{digest: digest} = version} = NewYou.Temperament.create_candidate(author, subject, id)

  refuse_down.(20_261_214_142_216, NewYou.Repo.Migrations.Well328AssessmentCandidates)
  [20_261_214_154_257] = Ecto.Migrator.run(Repo, :up, to: 20_261_214_154_257, log: false)
  ^before = read.()
  {:ok, ^version} = NewYou.Temperament.create_candidate(author, subject, id)
  {:ok, :ok} = P813HoldFixture.step_up(target, :assessment_review)
  reviewer = NewYou.CandidateFixtures.access(target, actor, signer, :en)
  request = Ecto.UUID.generate()
  {:ok, receipt} = NewYou.Content.AssessmentReview.review(reviewer, :en, id, subject, request)
  {:ok, ^receipt} = NewYou.Content.AssessmentReview.approve(reviewer, :en, request, digest)

  refuse_down.(20_261_214_154_257, NewYou.Repo.Migrations.Well328ContentDecisions)
  ^before = read.()
  {:ok, ^version} = NewYou.Temperament.create_candidate(author, subject, id)
  {:ok, ^receipt} = NewYou.Content.AssessmentReview.approve(reviewer, :en, request, digest)
end)

IO.puts("WELL-328 populated forward migration, guarded rollback and owner replay PASS")
