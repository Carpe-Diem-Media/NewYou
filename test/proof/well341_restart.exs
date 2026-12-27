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

  case cut do
    "mixed" ->
      {:ok, a} = Temperament.attempt_status(credentials, id)
      input = %{binding: a.binding, locale: a.locale, revision: 1, change: %{"q1" => "o1"}}
      {:error, :unavailable} = Temperament.save_progress(credentials, id, input)

      {:ok, %{revision: 2}} =
        Temperament.save_progress(credentials, id, %{input | change: {:feedback, true}})

      IO.puts("S1_COMPLETED")

    ["preserve", cycle] ->
      %{deadline: deadline, claim_id: ^cycle} = Ash.get!(Attempt, id, authorize?: false)
      Process.put({Temperament.Attempts, :clock}, DateTime.add(deadline, 1, :microsecond))

      preserve = fn claim ->
        NewYou.Proof.PlanPaymentObservation.produce(%{
          scope: :assessment_technical_failure,
          attempt_id: id,
          claim_id: claim
        })
        |> Temperament.preserve_attempt()
      end

      {:error, :unavailable} = preserve.(Ecto.UUID.generate())
      {:ok, %{state: :recovery_required}} = preserve.(cycle)
      {:error, :unavailable} = Temperament.Attempts.expire(id)

      {:ok, [{{_, ^id}, {:error, :unavailable}}]} =
        NewYou.Communications.run_assessment_reminders(nil)

      IO.puts("S1_COMPLETED")

    "reconcile" ->
      {:ok, [{{_, ^id}, {:ok, :closed}}]} = NewYou.Communications.run_assessment_reminders(nil)
      {:ok, :closed} = Temperament.Attempts.reconcile(id)
      IO.puts("S1_COMPLETED")

    "release" ->
      {:ok, :expired} = Temperament.Attempts.expire(id)
      interrupt.()

    _ ->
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
