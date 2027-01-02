if System.get_env("WELL611_BROWSER_PROOF") == "1" do
  defmodule NewYouWeb.HealthFixtureBrowserTest do
    use ExUnit.Case, async: false

    alias NewYou.{Health, Identity}
    alias NewYou.Commerce.PaidFixtureBundle
    alias NewYou.Proof.{P805, P805Browser}
    alias NewYou.Privacy.SyntheticSuppression
    import NewYou.Commerce.OfferFixtures, only: [proof: 1]

    @tag timeout: 180_000
    test "actual browser contexts, durable save/reload, exact lost ACK retry, EN/AF, refusal and withdrawal" do
      Mix.Task.run("assets.build")

      P805.with_credential_fixture(fn ->
        Application.put_env(:new_you, :fp001_development_entry, true)
        {request, party} = account()
        {foreign, _} = account()
        {:ok, _} = NewYou.Commerce.OfferFixtures.set_credit(party, :none)
        source = PaidFixtureBundle.grant_unrelated_plan!(party)

        :ok =
          SyntheticSuppression.allow_health_storage(
            proof(%{scope: :allow_health_storage, subject_id: party.account_id})
          )

        {:ok, server} =
          Bandit.start_link(
            plug: {P805Browser.Endpoint, {self(), make_ref()}},
            ip: {127, 0, 0, 1},
            port: 0
          )

        try do
          {:ok, {_, port}} = ThousandIsland.listener_info(server)

          payload = %{
            origin: "http://127.0.0.1:#{port}",
            email: request.email,
            password: request.password,
            foreign_email: foreign.email,
            foreign_password: foreign.password
          }

          run_browser(payload, fn ->
            assert {:ok,
                    %{
                      fields: %{birth_date_marker: :present},
                      current_ids: %{birth_date_marker: [_]}
                    }} =
                     Health.intake_progress(party.credentials, source.purchase_id)

            assert :ok =
                     SyntheticSuppression.withdraw_health_storage(
                       proof(%{scope: :withdraw_health_storage, subject_id: party.account_id})
                     )
          end)

          assert {:error, :health_unavailable} =
                   Health.intake_progress(party.credentials, source.purchase_id)
        after
          Supervisor.stop(server)
        end
      end)
    end

    defp account do
      request = P805.request()
      {:ok, registration} = Identity.register(request)
      {:ok, :verified} = Identity.verify_email(registration.verification_proof)
      {:ok, credentials} = Identity.authenticate_password(request.email, request.password)
      :ok = SyntheticSuppression.register(credentials)
      {request, %{account_id: registration.account_id, credentials: credentials}}
    end

    # Bounded fixture-side rendezvous with Chrome, not an application route.
    # The only control message is the fixed withdrawal checkpoint. Its effect
    # is the real Privacy owner transaction on the independent test connection.
    defp run_browser(payload, withdraw) do
      env =
        case System.get_env("NEWYOU_BROWSER_TMPDIR") do
          nil -> []
          directory -> [{~c"TMPDIR", String.to_charlist(directory)}]
        end

      port =
        Port.open({:spawn_executable, System.find_executable("node")}, [
          :binary,
          :exit_status,
          :use_stdio,
          args: [Path.expand("../../proof/well611_health_fixture_browser.mjs", __DIR__)],
          env: env
        ])

      try do
        Port.command(port, Jason.encode!(payload) <> "\n")
        collect(port, "", withdraw, false, false)
      after
        if Port.info(port), do: Port.close(port)
      end
    end

    defp collect(port, pending, withdraw, withdrawn?, passed?) do
      receive do
        {^port, {:data, chunk}} when byte_size(pending) + byte_size(chunk) <= 2048 ->
          parts = String.split(pending <> chunk, "\n")
          {lines, [rest]} = Enum.split(parts, -1)

          {withdrawn?, passed?} =
            Enum.reduce(lines, {withdrawn?, passed?}, fn
              "WITHDRAW", {false, false} ->
                withdraw.()
                Port.command(port, "CONTINUE\n")
                {true, false}

              "PASS", {true, false} ->
                {true, true}

              _, _ ->
                flunk("unexpected bounded browser proof progress")
            end)

          collect(port, rest, withdraw, withdrawn?, passed?)

        {^port, {:exit_status, 0}} ->
          assert pending == "" and withdrawn? and passed?

        {^port, {:exit_status, _}} ->
          flunk("bounded Health fixture browser proof failed")
      after
        90_000 -> flunk("bounded Health fixture browser deadline")
      end
    end
  end
end
