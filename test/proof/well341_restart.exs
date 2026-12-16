alias NewYou.{Repo, Temperament, Temperament.Attempt}
alias Ecto.Adapters.SQL.Sandbox
:test = Mix.env()
:ok = Sandbox.checkout(Repo, sandbox: false)

try do
  %{"id" => id, "cut" => cut, "credentials" => auth, "fixture_key" => key} =
    Jason.decode!(IO.gets(""))

  Application.put_env(:new_you, :identity_token_signing_secret, Base.decode64!(key))
  credentials = %{session_id: auth["session_id"], token: auth["token"]}
  IO.puts("P815_STARTED")

  interrupt = fn ->
    IO.puts("P815_CHECKPOINT")
    IO.puts("P815_INTERRUPT_READY")
    Process.sleep(:infinity)
  end

  IO.puts("P815_OPERATION")

  if cut == "release" do
    {:ok, :expired} = Temperament.Attempts.expire(id)
    interrupt.()
  else
    {:ok, a} = Temperament.attempt_status(credentials, id)
    input = %{binding: a.binding, locale: a.locale, revision: 0, change: %{"q1" => "o1"}}

    save = fn ->
      {:ok, %{revision: 1}} = Temperament.save_progress(credentials, id, input)
    end

    case cut do
      "before" ->
        Ash.transact(Attempt, fn ->
          save.()
          interrupt.()
        end)

      "after" ->
        save.()
        interrupt.()

      "retry" ->
        save.()
        IO.puts("S1_COMPLETED")
    end
  end
after
  Sandbox.checkin(Repo)
end
