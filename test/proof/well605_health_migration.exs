alias NewYou.{Health, Repo}
alias NewYou.Health.Assertion
alias NewYou.Privacy.SyntheticSuppression
alias NewYou.Repo.Migrations.Well605NativeHealthAssertions
alias Ecto.Adapters.SQL.Sandbox
import NewYou.Commerce.OfferFixtures
import NewYou.Proof.DeclarationFixtures, only: [with_source: 2]

:test = Mix.env()
System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
:ok = NewYou.LocalConfig.verify_disposable_test!(NewYou.LocalConfig.repo(:test))
[target] = Path.wildcard("priv/repo/migrations/*_well605_native_health_assertions.exs")
version = target |> Path.basename() |> String.split("_", parts: 2) |> hd() |> String.to_integer()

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

Sandbox.unboxed_run(Repo, fn ->
  applied = fn ->
    Repo.query!("SELECT version FROM schema_migrations ORDER BY version").rows
    |> List.flatten()
  end

  # Establish the exact checked-in predecessor prefix, including any newly
  # landed earlier migration, before proving only the W605 transition.
  ^prefix = applied.()
  # Seed predecessor-schema synthetic state only; the current Resource has
  # the additional field, so historical setup cannot use its future shape.
  subject = Ecto.UUID.dump!(Ecto.UUID.generate())

  Repo.query!(
    "INSERT INTO privacy_synthetic_deletion_scopes(subject_id, suppressed, declaration_purpose, attempt_purpose) VALUES ($1, true, 'withdrawn', 'withdrawn')",
    [subject]
  )

  before = fn ->
    Repo.query!(
      "SELECT subject_id,suppressed,declaration_purpose,attempt_purpose FROM privacy_synthetic_deletion_scopes WHERE subject_id=$1",
      [subject]
    ).rows
  end

  prior = before.()
  [^version] = Ecto.Migrator.run(Repo, :up, to: version, log: false)
  ^expected = applied.()
  ^prior = before.()

  [["unset"]] =
    Repo.query!(
      "SELECT health_storage_purpose FROM privacy_synthetic_deletion_scopes WHERE subject_id=$1",
      [subject]
    ).rows

  [[0]] = Repo.query!("SELECT count(*) FROM health_assertions").rows
  :ok = Ecto.Migrator.down(Repo, version, Well605NativeHealthAssertions, log: false)
  ^prefix = applied.()
  ^prior = before.()
  [[nil]] = Repo.query!("SELECT to_regclass('health_assertions')").rows
  [^version] = Ecto.Migrator.run(Repo, :up, to: version, log: false)
  ^expected = applied.()
  ^prior = before.()
end)

with_source(:plan, fn party, purchase ->
  :ok =
    SyntheticSuppression.allow_health_storage(
      proof(%{scope: :allow_health_storage, subject_id: party.account_id})
    )

  input = %{
    operation_id: uuid(),
    kind: :observation,
    value: :fixture_a,
    effective_at: ~U[2026-12-18 10:00:00.000000Z]
  }

  {:ok, id} = Health.record_assertion(party.credentials, purchase, input)
  row = Ash.get!(Assertion, id, authorize?: false)

  refuse = fn ->
    try do
      Ecto.Migrator.down(Repo, version, Well605NativeHealthAssertions, log: false)
      raise "rollback discarded Health history or terminal scope"
    rescue
      error in Postgrex.Error ->
        %{
          code: :raise_exception,
          message: "Roll forward to preserve Health history and terminal Privacy decisions"
        } = error.postgres
    end

    [[^version]] =
      Repo.query!("SELECT version FROM schema_migrations WHERE version=$1", [version]).rows

    :ok
  end

  # Nonempty history and current purpose must be preserved together.
  :ok = refuse.()
  ^row = Ash.get!(Assertion, id, authorize?: false)

  :ok =
    SyntheticSuppression.withdraw_health_storage(
      proof(%{scope: :withdraw_health_storage, subject_id: party.account_id})
    )

  nil = Ash.get!(Assertion, id, authorize?: false, error?: false)
  # Even after the lawful fictional erasure, the terminal purpose cannot reset.
  :ok = refuse.()

  {:error, :suppression_unavailable} =
    SyntheticSuppression.allow_health_storage(
      proof(%{scope: :allow_health_storage, subject_id: party.account_id})
    )

  {:error, :health_unavailable} = Health.record_assertion(party.credentials, purchase, input)
end)

IO.puts(
  "WELL-605 migration up/down/up preserved predecessor scope; populated and terminal-only rollback refused"
)
