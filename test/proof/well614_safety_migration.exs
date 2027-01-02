alias NewYou.{Health, Safety, Repo}
alias NewYou.Repo.Migrations.Well614NativeSafetyBasis
alias NewYou.Privacy.SyntheticSuppression
import NewYou.Commerce.OfferFixtures
import NewYou.Proof.DeclarationFixtures, only: [with_source: 2]

:test = Mix.env()
System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
:ok = NewYou.LocalConfig.verify_disposable_test!(NewYou.LocalConfig.repo(:test))
[target] = Path.wildcard("priv/repo/migrations/*_well614_native_safety_basis.exs")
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
    SyntheticSuppression.allow_health_storage(
      proof(%{
        scope: :allow_health_storage,
        subject_id: party.account_id
      })
    )

  {:ok, intake_id} =
    Health.record_intake_assertion(party.credentials, purchase, %{
      operation_id: uuid(),
      kind: :observation,
      field_key: :height,
      catalogue_version: :fixture_v1,
      effective_at: ~U[2026-12-18 10:00:00.000000Z],
      value: :unknown
    })

  snapshot = fn ->
    {
      Repo.query!("SELECT * FROM health_assertions WHERE id=$1", [Ecto.UUID.dump!(intake_id)]).rows,
      Repo.query!(
        "SELECT subject_id,suppressed,health_storage_purpose,attempt_purpose,declaration_purpose FROM privacy_synthetic_deletion_scopes WHERE subject_id=$1",
        [Ecto.UUID.dump!(party.account_id)]
      ).rows
    }
  end

  before = snapshot.()
  :ok = Ecto.Migrator.down(Repo, version, Well614NativeSafetyBasis, log: false)
  ^prefix = applied.()
  ^before = snapshot.()
  [[nil]] = Repo.query!("SELECT to_regclass('safety_evidence_bases')").rows
  [^version] = Ecto.Migrator.run(Repo, :up, to: version, log: false)
  ^expected = applied.()
  ^before = snapshot.()

  [["unset"]] =
    Repo.query!(
      "SELECT safety_preparation_purpose FROM privacy_synthetic_deletion_scopes WHERE subject_id=$1",
      [Ecto.UUID.dump!(party.account_id)]
    ).rows

  :ok =
    SyntheticSuppression.allow_safety_preparation(
      proof(%{
        scope: :allow_safety_preparation,
        subject_id: party.account_id
      })
    )

  {:ok, pin} = Safety.basis_candidate(party.credentials, purchase)

  {:ok, %{receipt_id: id, evaluator: :unavailable}} =
    Safety.retain_basis(party.credentials, purchase, pin)

  refuse = fn ->
    try do
      Ecto.Migrator.down(Repo, version, Well614NativeSafetyBasis, log: false)
      raise "rollback discarded Safety receipt or explicit purpose"
    rescue
      error in Postgrex.Error ->
        %{
          code: :raise_exception,
          message: "Roll forward to preserve Safety evidence and synthetic Privacy decisions"
        } = error.postgres
    end

    ^expected = applied.()

    :ok
  end

  :ok = refuse.()

  {:ok, %{receipt_id: ^id, status: :current, evaluator: :unavailable}} =
    Safety.current_basis(party.credentials, purchase)

  :ok =
    SyntheticSuppression.withdraw_safety_preparation(
      proof(%{
        scope: :withdraw_safety_preparation,
        subject_id: party.account_id
      })
    )

  [[0]] =
    Repo.query!("SELECT count(*) FROM safety_evidence_bases WHERE recipient_id=$1", [
      Ecto.UUID.dump!(party.account_id)
    ]).rows

  ^before = snapshot.()
  :ok = refuse.()
  {:error, :safety_unavailable} = Safety.retain_basis(party.credentials, purchase, pin)

  {:ok, %{current_ids: %{height: [^intake_id]}}} =
    Health.intake_progress(party.credentials, purchase)
end)

IO.puts(
  "WELL-614 migration preserves predecessor Health and Privacy; retained and terminal-only Safety rollback refused"
)
