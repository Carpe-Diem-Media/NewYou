alias NewYou.{Repo, Temperament, Proof.P805}
alias NewYou.Privacy.SyntheticSuppression
alias NewYou.Commerce.{PaidFixtureBundle, OfferFixtures}
import NewYou.CandidateFixtures
import NewYou.Proof.DeclarationFixtures
:test = Mix.env()
System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
:ok = NewYou.LocalConfig.verify_disposable_test!(NewYou.LocalConfig.repo(:test))
Mix.Task.run("ecto.migrate", ["--to", "20261215125918", "--quiet"])
Mix.Task.run("app.start")

Ecto.Adapters.SQL.Sandbox.unboxed_run(Repo, fn ->
  id = Ecto.UUID.generate()

  Repo.query!(
    "INSERT INTO privacy_synthetic_deletion_scopes(subject_id,suppressed) VALUES ($1,true)",
    [Ecto.UUID.dump!(id)]
  )

  [20_261_215_191_110] = Ecto.Migrator.run(Repo, :up, to: 20_261_215_191_110, log: false)

  %{suppressed?: true, attempt_purpose: :unset} =
    Ash.get!(NewYou.Privacy.SyntheticDeletionScope, id, authorize?: false)
end)

P805.with_credential_fixture(fn ->
  f = with_publisher(parties())
  c = approved(f, package())
  {:ok, ^c} = Temperament.publish_candidate(f.publisher, c)

  PaidFixtureBundle.with_paid_bundle(fn paid ->
    p = paid.recipient
    before = rights(p)
    version = 20_261_215_191_150
    [^version] = Ecto.Migrator.run(Repo, :up, to: version, log: false)
    ^before = rights(p)

    :ok =
      SyntheticSuppression.allow_attempts(
        OfferFixtures.proof(%{scope: :allow_attempts, subject_id: p.account_id})
      )

    request = %{
      author_id: f.author.id,
      operation_id: Ecto.UUID.generate(),
      binding: c,
      locale: "en",
      purchase_id: paid.accepted.purchase_id
    }

    {:ok, a} = Temperament.start_attempt(p.credentials, request)

    try do
      Ecto.Migrator.down(Repo, version, NewYou.Repo.Migrations.Well336Unclaimed, log: false)
      raise "rollback discarded an attempt"
    rescue
      e in Postgrex.Error ->
        %{code: :raise_exception, message: "retained Assessment data requires forward recovery"} =
          e.postgres
    end

    {:ok, ^a} = Temperament.attempt_status(p.credentials, a.id)
    ^before = rights(p)
  end)
end)

IO.puts(
  "WELL-336 populated migration preserved suppression, publication, original rights and attempt"
)
