alias NewYou.{Health, Repo}
alias NewYou.Repo.Migrations.Well608NativeIntake
import NewYou.Commerce.OfferFixtures
import NewYou.Proof.DeclarationFixtures, only: [with_source: 2]

:test = Mix.env()
System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
:ok = NewYou.LocalConfig.verify_disposable_test!(NewYou.LocalConfig.repo(:test))
[target] = Path.wildcard("priv/repo/migrations/*_well608_native_intake.exs")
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
true = is_integer(List.last(prefix))
expected = prefix ++ [version]
^expected = versions

Mix.Task.run("ecto.migrate", ["--quiet"])
Mix.Task.run("app.start")

with_source(:plan, fn party, purchase ->
  applied = fn ->
    Repo.query!("SELECT version FROM schema_migrations ORDER BY version").rows
    |> List.flatten()
  end

  ^expected = applied.()

  :ok =
    NewYou.Privacy.SyntheticSuppression.allow_health_storage(
      proof(%{scope: :allow_health_storage, subject_id: party.account_id})
    )

  legacy = %{
    operation_id: uuid(),
    kind: :observation,
    value: :fixture_a,
    effective_at: ~U[2026-12-18 10:00:00.000000Z]
  }

  {:ok, legacy_id} = Health.record_assertion(party.credentials, purchase, legacy)
  {:ok, [%{id: ^legacy_id}]} = Health.assertion_history(party.credentials, purchase)

  snapshot = fn ->
    Repo.query!(
      """
      SELECT id,recipient_id,purchase_id,right_id,payment_id,operation_id,kind,value,parent_id,version,effective_at,known_at,origin
      FROM health_assertions WHERE id=$1
      """,
      [Ecto.UUID.dump!(legacy_id)]
    ).rows
  end

  old = snapshot.()

  # A schema-only rollback is safe for legacy assertions and their exact
  # immutable provenance while no structured rows exist.
  :ok = Ecto.Migrator.down(Repo, version, Well608NativeIntake, log: false)
  ^prefix = applied.()
  ^old = snapshot.()
  [^version] = Ecto.Migrator.run(Repo, :up, to: version, log: false)
  ^expected = applied.()
  ^old = snapshot.()
  {:ok, ^legacy_id} = Health.record_assertion(party.credentials, purchase, legacy)

  input = %{
    operation_id: uuid(),
    kind: :observation,
    value: :unknown,
    field_key: :height,
    catalogue_version: :fixture_v1,
    effective_at: ~U[2026-12-18 10:00:00.000000Z]
  }

  {:ok, intake_id} = Health.record_intake_assertion(party.credentials, purchase, input)

  {:ok, %{fields: %{height: :unknown}, current_ids: %{height: [^intake_id]}} = progress} =
    Health.intake_progress(party.credentials, purchase)

  try do
    Ecto.Migrator.down(Repo, version, Well608NativeIntake, log: false)
    raise "rollback lost structured intake"
  rescue
    error in Postgrex.Error ->
      %{
        code: :raise_exception,
        message: "Roll forward to preserve structured Health intake provenance"
      } = error.postgres
  end

  ^expected = applied.()

  ^old = snapshot.()
  {:ok, ^intake_id} = Health.record_intake_assertion(party.credentials, purchase, input)
  {:ok, ^progress} = Health.intake_progress(party.credentials, purchase)
end)

IO.puts(
  "WELL-608 migration rollback/reapply preserved legacy assertions; structured history blocked destructive down"
)
