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

P805.with_credential_fixture(fn ->
  actor = P813HoldFixture.member()
  target = P813HoldFixture.member()
  signer = P813HoldFixture.member()
  grant = P813HoldFixture.grant(actor, target, signer, :identity_lookup)

  read = fn ->
    Ash.get!(IdentityGrant, grant.id, authorize?: false)
    |> Map.take(Ash.Resource.Info.attributes(IdentityGrant) |> Enum.map(& &1.name))
  end

  before = read.()
  [20_261_214_142_216] = Ecto.Migrator.run(Repo, :up, to: 20_261_214_142_216, log: false)
  ^before = read.()
  %{grant_id: _} = NewYou.CandidateFixtures.access(actor, actor, signer, :author)
end)

IO.puts("WELL-328 populated forward migration PASS")
