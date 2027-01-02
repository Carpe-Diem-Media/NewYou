# Explicitly run only through the disposable TEST wrapper on an empty database.
# This checks real prior-schema preservation and downgrade refusal with retained
# external source, without importing any actual private source text.
alias NewYou.{Repo, Temperament}
alias NewYou.Temperament.Candidate
alias NewYou.Proof.P805
import NewYou.CandidateFixtures

:test = Mix.env()
System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
:ok = NewYou.LocalConfig.verify_disposable_test!(NewYou.LocalConfig.repo(:test))
version = 20_270_102_053_500
Mix.Task.run("ecto.migrate", ["--to", Integer.to_string(version - 1), "--quiet"])
Mix.Task.run("app.start")

hash = fn value ->
  :crypto.hash(:sha256, :erlang.term_to_binary(value, [:deterministic]))
  |> Base.encode16(case: :lower)
end

P805.with_credential_fixture(fn ->
  f = parties()
  {:ok, neutral} = Temperament.create_candidate(f.writer, package(), Ecto.UUID.generate())
  before = Ash.get!(Candidate, neutral.id, authorize?: false)

  [^version] = Ecto.Migrator.run(Repo, :up, to: version, log: false)
  ^before = Ash.get!(Candidate, neutral.id, authorize?: false)
  {:ok, ^neutral} = Temperament.create_candidate(f.writer, package(), neutral.id)

  external = parties()
  locales = %{"en" => String.duplicate("a", 64), "af" => String.duplicate("b", 64)}

  method = %{
    id: "migration_fiction",
    version: 1,
    policy: :equal_unit,
    axes: ~w(a b c d),
    locale_digests: locales,
    questions: %{"q1" => Map.new(Enum.zip(~w(o1 o2 o3 o4), ~w(a b c d)))}
  }

  receipt = %{
    "id" => "migration_fiction_receipt",
    "ticket" => "WELL-607",
    "method_id" => method.id,
    "method_version" => method.version,
    "method_digest" => hash.(method),
    "packet_digest" => String.duplicate("c", 64),
    "locale_digests" => locales
  }

  source =
    package()
    |> Map.merge(%{
      "source" => "external-test-v1",
      "policy" => %{"kind" => "equal-unit-v1", "axes" => method.axes},
      "receipt" => receipt
    })

  # A direct malformed persistence attempt is a negative DB constraint probe,
  # not an alternate application path. All positive records use the owner API.
  malformed = update_in(source["receipt"], &Map.delete(&1, "method_digest"))
  bad_id = Ecto.UUID.generate()

  attrs = %{
    id: bad_id,
    author_id: external.author.id,
    grant_id: external.writer.grant_id,
    grant_version: 1,
    digest: hash.(malformed),
    version: 1,
    subject: malformed
  }

  {:error, %Ash.Error.Invalid{errors: errors}} =
    Ash.create(Candidate, attrs, action: :submit, authorize?: false)

  true =
    Enum.any?(errors, fn
      %Ash.Error.Changes.InvalidAttribute{field: :subject} -> true
      _ -> false
    end)

  {:ok, nil} = Ash.get(Candidate, bad_id, authorize?: false, error?: false)

  entry = %{
    author_id: external.author.id,
    ticket: "WELL-607",
    version: 1,
    candidate_digest: hash.(source),
    packet_digest: receipt["packet_digest"],
    method_id: method.id,
    method_version: method.version,
    method_digest: hash.(method),
    locale_digests: locales
  }

  registry = :external_assessment_source_receipts
  previous = Application.fetch_env(:new_you, registry)

  try do
    Application.put_env(:new_you, registry, %{receipt["id"] => entry})
    {:ok, imported} = Temperament.create_candidate(external.writer, source, Ecto.UUID.generate())
    external_before = Ash.get!(Candidate, imported.id, authorize?: false)

    try do
      Ecto.Migrator.down(Repo, version, NewYou.Repo.Migrations.Well607ExternalAssessmentSource,
        log: false
      )

      raise "retained external source did not prevent rollback"
    rescue
      e in Postgrex.Error ->
        %{
          code: :raise_exception,
          message: "retained external Assessment source requires forward recovery"
        } = e.postgres
    end

    true = version in Ecto.Migrator.migrated_versions(Repo)
    ^before = Ash.get!(Candidate, neutral.id, authorize?: false)
    ^external_before = Ash.get!(Candidate, imported.id, authorize?: false)
    {:ok, ^imported} = Temperament.create_candidate(external.writer, source, imported.id)
  after
    case previous do
      {:ok, value} -> Application.put_env(:new_you, registry, value)
      :error -> Application.delete_env(:new_you, registry)
    end
  end
end)

IO.puts(
  "WELL-607 populated forward migration, malformed receipt constraint, retained external rollback and exact owner replay PASS"
)
