alias NewYou.{Repo, Temperament}
alias NewYou.Temperament.{AssessmentReport, Attempt}
alias Ecto.Adapters.SQL.Sandbox
require Ash.Query

:test = Mix.env()
:ok = Sandbox.checkout(Repo, sandbox: false)

try do
  private_input =
    case Jason.decode(IO.gets("")) do
      {:ok, %{"id" => _, "cut" => _, "credentials" => %{}, "fixture_key" => _} = value} ->
        value

      _ ->
        raise "invalid TEST restart input"
    end

  %{"id" => id, "cut" => cut, "credentials" => auth, "fixture_key" => key} = private_input
  {:ok, fixture_key} = Base.decode64(key)
  Application.put_env(:new_you, :identity_token_signing_secret, fixture_key)
  credentials = %{session_id: auth["session_id"], token: auth["token"]}
  IO.puts("P815_STARTED")

  recover = fn ->
    report_id =
      case Temperament.recover_report(credentials, id) do
        {:ok, %{state: :report_prepared, id: ^id, report_ref: report_id}} -> report_id
        _ -> raise "TEST report recovery unavailable"
      end

    # Verify immutable owner report on this fresh connection. No report
    # contents, participant identifiers or credentials cross output.
    true =
      match?(
        {:ok, [%AssessmentReport{id: ^report_id}]},
        AssessmentReport
        |> Ash.Query.filter(id == ^report_id)
        |> Ash.read(authorize?: false)
      )
  end

  interrupt = fn ->
    IO.puts("P815_CHECKPOINT")
    IO.puts("P815_INTERRUPT_READY")
    Process.sleep(:infinity)
  end

  IO.puts("P815_OPERATION")

  case cut do
    "before" ->
      Ash.transact(Attempt, fn ->
        recover.()
        interrupt.()
      end)

    "after" ->
      recover.()
      interrupt.()

    "retry" ->
      recover.()
      IO.puts("S1_COMPLETED")

    "denied" ->
      true = match?({:error, :unavailable}, Temperament.recover_report(credentials, id))
      IO.puts("S1_COMPLETED")
  end
after
  Sandbox.checkin(Repo)
end
