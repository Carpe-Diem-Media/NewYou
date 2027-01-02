alias NewYou.{Repo, Temperament}
alias NewYou.Temperament.{AssessmentResult, Attempt}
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
    true =
      match?(
        {:ok, %{state: :result_prepared, id: ^id}},
        Temperament.recover_submission(credentials, id)
      )

    # Exercise the persisted owner result on this child's own connection. No
    # result payload, credentials, or receipt identifiers cross its output.
    true =
      match?(
        {:ok, [%AssessmentResult{}]},
        AssessmentResult
        |> Ash.Query.filter(attempt_id == ^id)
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
      # Owner composition is inside this actual outer transaction. Process
      # death at the cut must rollback the newly written result.
      Ash.transact(Attempt, fn ->
        recover.()
        interrupt.()
      end)

    "after" ->
      # The exact owner call returned from its committed top-level transaction,
      # but termination precedes acknowledgement to the parent fixture.
      recover.()
      interrupt.()

    "retry" ->
      recover.()
      IO.puts("S1_COMPLETED")

    "denied" ->
      true = match?({:error, :unavailable}, Temperament.recover_submission(credentials, id))
      IO.puts("S1_COMPLETED")
  end
after
  Sandbox.checkin(Repo)
end
