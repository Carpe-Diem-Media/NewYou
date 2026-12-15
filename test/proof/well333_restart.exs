alias Ecto.Adapters.SQL.Sandbox
alias NewYou.{Audit, Repo}

:test = Mix.env()
%{"candidate" => candidate, "admission" => id} = Jason.decode!(IO.gets(""))

Sandbox.unboxed_run(Repo, fn ->
  {:ok, [^id]} = Audit.pending_assessment_disclosures(candidate)

  {:ok, %{disclosure_id: ^id, observation: :unknown} = receipt} =
    Audit.settle_assessment_disclosure(id, :unknown)

  {:ok, ^receipt} = Audit.settle_assessment_disclosure(id, :unknown)
  {:ok, []} = Audit.pending_assessment_disclosures(candidate)
end)

IO.puts("S1_COMPLETED")
