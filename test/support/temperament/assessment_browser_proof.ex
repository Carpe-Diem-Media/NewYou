defmodule NewYou.Temperament.AssessmentBrowserProof do
  @moduledoc false

  import ExUnit.Assertions
  import NewYou.CandidateFixtures
  import NewYou.Commerce.OfferFixtures, only: [proof: 1]

  alias Ecto.Adapters.SQL.Sandbox
  alias NewYou.{Identity, Repo, Temperament}
  alias NewYou.Commerce.PaidFixtureBundle
  alias NewYou.Privacy.SyntheticSuppression
  alias NewYou.Proof.P805
  alias NewYouWeb.Endpoint

  @browser_fixture_keys ~w(
    fp001_development_entry
    identity_registration_binding_keys
    identity_token_signing_secret
    identity_mfa_keyring
    communications_keyring
    p8_08_browser_development_fixtures
  )a
  @initial_port 4234
  @recovery_port 4235

  @doc """
  Runs two real, loopback-only Chrome sessions using disposable TEST.
  Invoke with `bash tools/disposable_test.sh PORT -- mix do ecto.migrate --quiet + run --no-start -e
  'NewYou.Temperament.AssessmentBrowserProof.run()'` after `mix assets.build`.
  BROWSER_TOOLS_ROOT points to the existing local Puppeteer tools.
  """
  def run do
    assert_disposable()
    {:ok, _} = Application.ensure_all_started(:ex_unit)
    start_endpoint(@initial_port)
    :ok = Sandbox.mode(Repo, :manual)

    for locale <- ["en", "af"] do
      P805.with_credential_fixture(fn -> exercise(locale, @initial_port) end)
    end
  end

  @doc false
  def serve_recovery do
    assert_disposable()
    publisher = System.fetch_env!("ASSESSMENT_PROOF_PUBLISHER")
    assert Ecto.UUID.cast(publisher) == {:ok, publisher}

    fixture =
      "ASSESSMENT_PROOF_RUNTIME"
      |> System.fetch_env!()
      |> Base.url_decode64!()
      |> :erlang.binary_to_term([:safe])

    for key <- @browser_fixture_keys, Map.has_key?(fixture, key) do
      Application.put_env(:new_you, key, Map.fetch!(fixture, key))
    end

    Application.put_env(:new_you, :synthetic_participant_assessment_publisher, publisher)
    start_endpoint(@recovery_port)
    :ok = Sandbox.mode(Repo, :auto)
    Process.sleep(:infinity)
  end

  defp assert_disposable do
    true = Mix.env() == :test and is_binary(System.get_env("NEWYOU_DISPOSABLE_TEST_ID"))
  end

  defp start_endpoint(port) do
    config = Application.fetch_env!(:new_you, Endpoint)

    Application.put_env(
      :new_you,
      Endpoint,
      Keyword.merge(config,
        server: true,
        http: [ip: {127, 0, 0, 1}, port: port],
        check_origin: ["http://localhost:#{port}"]
      )
    )

    {:ok, _} = Application.ensure_all_started(:new_you)
  end

  defp exercise(locale, port) do
    publisher = with_publisher(parties())
    subject = package()

    subject =
      Enum.reduce(~w(questions en af), subject, fn key, acc ->
        put_in(acc, [key, "q2"], subject[key]["q1"])
      end)
      |> Map.put("scored", ["q1", "q2"])

    binding = approved(publisher, subject)
    assert {:ok, ^binding} = Temperament.publish_candidate(publisher.publisher, binding)

    request = P805.request(%{preferred_language: if(locale == "af", do: :af, else: :en)})
    assert {:ok, registration} = Identity.register(request)
    assert {:ok, :verified} = Identity.verify_email(registration.verification_proof)
    assert {:ok, credentials} = Identity.authenticate_password(request.email, request.password)
    assert :ok = SyntheticSuppression.register(credentials)

    recipient = %{account_id: registration.account_id, credentials: credentials}

    PaidFixtureBundle.with_paid_bundle(
      &visit(&1, request, publisher.author.id, locale, port),
      recipient
    )
  end

  defp visit(%{recipient: participant}, request, publisher, locale, port) do
    assert :ok =
             SyntheticSuppression.allow_attempts(
               proof(%{scope: :allow_attempts, subject_id: participant.account_id})
             )

    Application.put_env(:new_you, :synthetic_participant_assessment_publisher, publisher)
    :ok = Sandbox.mode(Repo, {:shared, self()})

    try do
      args = ["test/assets/assessment_journey_browser.mjs"]

      env = [
        {"ASSESSMENT_PROOF_URL", "http://localhost:#{port}"},
        {"ASSESSMENT_PROOF_RECOVERY_URL", "http://localhost:#{@recovery_port}"},
        {"ASSESSMENT_PROOF_PUBLISHER", publisher},
        {"ASSESSMENT_PROOF_RUNTIME", runtime()},
        {"ASSESSMENT_PROOF_EMAIL", request.email},
        {"ASSESSMENT_PROOF_PASSWORD", request.password},
        {"ASSESSMENT_PROOF_LOCALE", locale}
      ]

      {output, status} = System.cmd("node", args, env: env, stderr_to_stdout: true)
      IO.write(output)
      assert status == 0

      assert {:ok, %{answers: %{"q1" => "o2"}, revision: 1}} =
               Temperament.participant_assessment(participant.credentials, locale, :screen)
    after
      :ok = Sandbox.mode(Repo, :manual)
      Application.delete_env(:new_you, :synthetic_participant_assessment_publisher)
    end
  end

  defp runtime do
    :new_you
    |> Application.get_all_env()
    |> Keyword.take(@browser_fixture_keys)
    |> Map.new()
    |> :erlang.term_to_binary()
    |> Base.url_encode64()
  end
end
