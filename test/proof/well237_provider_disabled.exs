alias NewYou.{Commerce, Identity, Privacy}

for module <- [
      Commerce.FixtureCommercialCases,
      Commerce.FixtureCommercialDecisions,
      Identity.FixtureCommercialGrants,
      Privacy.FixtureCommercialPurposes,
      NewYou.Proof.PlanPaymentObservation
    ] do
  false = Code.ensure_loaded?(module)
end

for {resource, action} <- [
      {Identity.IdentityGrant, :provision_fixture_commercial_approver},
      {Identity.IdentityGrant, :approve_fixture_commercial_grant},
      {Commerce.FixtureCommercialDecision, :propose},
      {Commerce.FixtureCommercialDecision, :consume},
      {Commerce.FixtureRefund, :satisfy_commercial_fixture},
      {Privacy.FixtureCommercialPurpose, :allow}
    ] do
  nil = Ash.Resource.Info.action(resource, action)
end

{:error, :commercial_grant_unavailable} = Identity.issue_fixture_commercial_grant(%{}, nil, %{})
{:error, :commercial_grant_unavailable} = Identity.revoke_fixture_commercial_grant(%{}, nil, nil)
{:error, :commercial_case_unavailable} = Commerce.read_fixture_commercial_case(%{}, nil, :payer)

{:error, :commercial_correction_unavailable} =
  Commerce.propose_fixture_commercial_correction(%{}, nil, %{})

{:error, :commercial_correction_unavailable} =
  Commerce.review_fixture_commercial_correction(%{}, nil, nil, :approve)

{:error, :commercial_correction_unavailable} =
  Commerce.apply_fixture_commercial_correction(%{}, nil, nil)

{:error, :commercial_correction_unavailable} =
  Commerce.finish_fixture_commercial_correction(%{}, nil, nil, :close)

{:error, :refund_unavailable} = Commerce.receive_fixture_commercial_settlement(%{})
{:error, :privacy_authority_unavailable} = Privacy.allow_fixture_commercial_case(nil, nil)
{:error, :privacy_authority_unavailable} = Privacy.withdraw_fixture_commercial_case(nil, nil)
nil = Process.whereis(NewYou.Repo)

# WELL-264: the Finance and Support browser view over this authority is TEST-only.
for module <- [NewYouWeb.CommercialCaseController, NewYouWeb.CommercialCaseHTML] do
  false = Code.ensure_loaded?(module)
end

{:error, :commercial_case_unavailable} =
  Commerce.read_fixture_operator_case(%{}, nil, {:finance, nil})

for method <- [:get, :post] do
  for path <- ["/dev/operator/commercial-case/en", "/dev/operator/commercial-case/af"] do
    %Plug.Conn{status: 404} =
      method
      |> Plug.Test.conn(path)
      |> NewYouWeb.RegistrationBoundary.call([])
  end
end

nil = Process.whereis(NewYou.Repo)

IO.puts("WELL-237 commercial authority is disabled for #{Mix.env()}")
