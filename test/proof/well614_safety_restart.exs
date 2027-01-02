alias NewYou.{Safety, Repo}
alias NewYou.Safety.EvidenceBasis
alias Ecto.Adapters.SQL.Sandbox

:test = Mix.env()
:ok = Sandbox.checkout(Repo, sandbox: false)

try do
  %{
    "purchase" => purchase,
    "cut" => cut,
    "credentials" => auth,
    "pin" => pin,
    "fixture_key" => key
  } = Jason.decode!(IO.gets(""))

  Application.put_env(:new_you, :identity_token_signing_secret, Base.decode64!(key))
  credentials = %{session_id: auth["session_id"], token: auth["token"]}
  %{"catalogue_version" => "fixture_v1", "revision" => revision, "digest" => digest} = pin
  pin = %{catalogue_version: :fixture_v1, revision: revision, digest: digest}

  IO.puts("P815_STARTED")

  interrupt = fn ->
    IO.puts("P815_CHECKPOINT")
    IO.puts("P815_INTERRUPT_READY")
    Process.sleep(:infinity)
  end

  IO.puts("P815_OPERATION")
  retain = fn -> {:ok, _} = Safety.retain_basis(credentials, purchase, pin) end

  case cut do
    "before" ->
      Ash.transact(EvidenceBasis, fn ->
        retain.()
        interrupt.()
      end)

    "after" ->
      retain.()
      interrupt.()

    "retry" ->
      retain.()
      IO.puts("S1_COMPLETED")
  end
after
  Sandbox.checkin(Repo)
end
