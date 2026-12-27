alias Ecto.Adapters.SQL.Sandbox
alias NewYou.{Repo, Temperament}
input = Jason.decode!(IO.gets(""))

Application.put_env(
  :new_you,
  :identity_token_signing_secret,
  Base.decode64!(input["signing_secret"])
)

a = input["access"]

access = %{
  author_id: a["author_id"],
  grant_id: a["grant_id"],
  credentials: %{token: a["credentials"]["token"], session_id: a["credentials"]["session_id"]}
}

b = input["binding"]
c = %{id: b["id"], version: b["version"], digest: b["digest"], reviews: b["reviews"]}
:ok = Sandbox.checkout(Repo, sandbox: false)

try do
  resolution = Temperament.eligible_version(access.author_id, "af")
  replay = Temperament.publish_candidate(access, c)

  case input["expected"] do
    "active" ->
      {:ok, %{binding: ^c, locale: "af"}} = resolution
      {:ok, ^c} = replay

    stage when stage in ["retired", "withdrawn"] ->
      {:error, :unavailable} = resolution
      {:error, :unavailable} = replay

      if stage == "retired" do
        {:ok, :retired} = Temperament.retire_candidate(access, c)
      else
        {:ok, :withdrawn} = Temperament.withdraw_candidate(access, c)
        {:error, :unavailable} = Temperament.retire_candidate(access, c)
      end
  end

  IO.puts("S1_COMPLETED")
after
  Sandbox.checkin(Repo)
end
