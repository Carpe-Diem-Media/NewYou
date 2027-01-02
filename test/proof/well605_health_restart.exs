alias NewYou.{Health, Repo}
alias NewYou.Health.Assertion
alias Ecto.Adapters.SQL.Sandbox

:test = Mix.env()
:ok = Sandbox.checkout(Repo, sandbox: false)

try do
  %{
    "purchase" => purchase,
    "cut" => cut,
    "credentials" => auth,
    "operation" => operation,
    "effective" => timestamp,
    "fixture_key" => key
  } =
    Jason.decode!(IO.gets(""))

  Application.put_env(:new_you, :identity_token_signing_secret, Base.decode64!(key))
  credentials = %{session_id: auth["session_id"], token: auth["token"]}
  {:ok, effective, 0} = DateTime.from_iso8601(timestamp)

  input = %{
    operation_id: operation,
    kind: :observation,
    effective_at: effective,
    value: :fixture_a
  }

  IO.puts("P815_STARTED")

  interrupt = fn ->
    IO.puts("P815_CHECKPOINT")
    IO.puts("P815_INTERRUPT_READY")
    Process.sleep(:infinity)
  end

  IO.puts("P815_OPERATION")
  write = fn -> {:ok, _} = Health.record_assertion(credentials, purchase, input) end

  case cut do
    "before" ->
      Ash.transact(Assertion, fn ->
        write.()
        interrupt.()
      end)

    "after" ->
      write.()
      interrupt.()

    "retry" ->
      write.()
      IO.puts("S1_COMPLETED")

    "denied" ->
      {:error, :health_unavailable} = Health.record_assertion(credentials, purchase, input)
      {:error, :health_unavailable} = Health.assertion_history(credentials, purchase)
      IO.puts("S1_COMPLETED")
  end
after
  Sandbox.checkin(Repo)
end
