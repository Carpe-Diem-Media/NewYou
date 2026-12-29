if System.get_env("WELL471_BROWSER_PROOF") == "1" do
  defmodule NewYouWeb.RestrictedAccountReturnBrowserTest do
    use ExUnit.Case, async: false

    alias NewYou.Identity
    alias NewYou.Proof.{P805, P805Browser}

    @tag timeout: 120_000
    test "restricted returns preserve brand and locale through keyboard sign-in and logout" do
      Mix.Task.run("assets.build")

      previous_entries = Application.fetch_env(:new_you, :restricted_account_entries)

      try do
        P805.with_credential_fixture(fn ->
          Application.put_env(:new_you, :fp001_development_entry, true)
          Application.put_env(:new_you, :restricted_account_entries, ["nuwe-jy", "demo-b"])
          request = P805.request()
          {:ok, registration} = Identity.register(request)
          {:ok, :verified} = Identity.verify_email(registration.verification_proof)

          {:ok, server} =
            Bandit.start_link(
              plug: {P805Browser.Endpoint, {self(), make_ref()}},
              ip: {127, 0, 0, 1},
              port: 0
            )

          try do
            {:ok, {_, port}} = ThousandIsland.listener_info(server)

            payload =
              Jason.encode!(%{
                origin: "http://127.0.0.1:#{port}",
                email: request.email,
                password: request.password
              })

            assert %{"stage" => "passed"} ==
                     P805Browser.run_port(
                       System.find_executable("node"),
                       Path.expand("../proof/restricted_account_return.mjs", __DIR__),
                       payload
                     )
          after
            Supervisor.stop(server)
          end
        end)
      after
        case previous_entries do
          {:ok, value} -> Application.put_env(:new_you, :restricted_account_entries, value)
          :error -> Application.delete_env(:new_you, :restricted_account_entries)
        end
      end
    end
  end
end
