alias NewYou.{Repo, Temperament}
alias NewYou.Proof.P805
import NewYou.CandidateFixtures
require Ash.Query

:test = Mix.env()
System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
:ok = NewYou.LocalConfig.verify_disposable_test!(NewYou.LocalConfig.repo(:test))
Mix.Task.run("ecto.migrate", ["--to", "20261214154257", "--quiet"])
Mix.Task.run("app.start")

P805.with_credential_fixture(fn ->
  original = parties()
  c = approved(original, package())
  read = fn -> Ash.get!(Temperament.Candidate, c.id, authorize?: false) end
  before = read.()
  version = 20_261_214_185_802
  [^version] = Ecto.Migrator.run(Repo, :up, to: version, log: false)
  ^before = read.()
  f = with_publisher(original)
  {:ok, ^c} = Temperament.publish_candidate(f.publisher, c)
  {:ok, :withdrawn} = Temperament.withdraw_candidate(f.publisher, c)

  try do
    Ecto.Migrator.down(Repo, version, NewYou.Repo.Migrations.Well330AssessmentPublications,
      log: false
    )

    raise "rollback erased history"
  rescue
    e in Postgrex.Error ->
      %{
        code: :raise_exception,
        message: "retained publication evidence requires forward recovery"
      } = e.postgres
  end

  true = version in Ecto.Migrator.migrated_versions(Repo)
  ^before = read.()
  {:error, :unavailable} = Temperament.publish_candidate(f.publisher, c)
  {:error, :unavailable} = Temperament.eligible_version(f.author.id, "en")

  for resource <- [
        Temperament.AssessmentPublication,
        NewYou.Content.AssessmentPublication,
        NewYou.Audit.AssessmentPublication
      ] do
    rows = resource |> Ash.Query.filter(candidate_id == ^c.id) |> Ash.read!(authorize?: false)
    [:published, :withdrawn] = Enum.sort(Enum.map(rows, & &1.stage))
    true = Enum.all?(rows, &(&1.reviews == c.reviews and &1.digest == c.digest))

    attrs =
      Map.take(hd(rows), [
        :actor_id,
        :author_id,
        :grant_id,
        :grant_version,
        :candidate_id,
        :version,
        :stage,
        :reviews,
        :digest
      ])

    {:error, _} = Ash.create(resource, attrs, action: :record, authorize?: false)

    {:error, _} =
      Ash.create(resource, %{attrs | stage: :retired, digest: String.duplicate("0", 64)},
        action: :record,
        authorize?: false
      )
  end
end)

IO.puts(
  "WELL-330 populated migration, exact bindings, invalid persistence and guarded rollback PASS"
)
