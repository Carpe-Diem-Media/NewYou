defmodule NewYou.Content.LoginVerificationPendingCopyTest do
  use ExUnit.Case, async: true

  alias NewYou.Content.LoginVerificationPendingCopy, as: Copy

  @moduletag :tmp_dir
  @payload "well329-login-verification-pending-v1.0.json"
  @approval "well329-login-verification-pending-owner-approval.json"
  @compile_error "WELL-329 compile-time copy is not the pinned owner-approved version"

  @approved %{
    "identity.login.verification_pending.title" =>
      {"Verify your email address", "Bevestig jou e-posadres"},
    "identity.login.unverified" =>
      {"Your account has not been verified yet. Please check your email and click the verification link to activate your account.",
       "Jou rekening is nog nie geverifieer nie. Gaan asseblief jou e-pos na en klik op die verifikasieskakel om jou rekening te aktiveer."},
    "identity.login.verification_pending.resend_prompt" =>
      {"Didn't receive the email?", "Het jy nie die e-pos ontvang nie?"},
    "identity.verification.resend.action" =>
      {"Resend verification email", "Stuur verifikasie-e-pos weer"},
    "identity.login.verification_pending.back" => {"Back to log in", "Terug na aanmelding"}
  }

  setup %{tmp_dir: root} do
    fixture_dir = Path.join(root, "docs/development/fixtures")
    File.mkdir_p!(fixture_dir)

    for name <- [@payload, @approval],
        do: File.cp!(Path.join("docs/development/fixtures", name), Path.join(fixture_dir, name))

    module = Module.concat(__MODULE__, "Isolated#{System.unique_integer([:positive])}")

    source =
      "lib/new_you/content/login_verification_pending_copy.ex"
      |> File.read!()
      |> String.replace(
        "defmodule NewYou.Content.LoginVerificationPendingCopy do",
        "defmodule #{inspect(module)} do"
      )

    on_exit(fn ->
      :code.purge(module)
      :code.delete(module)
    end)

    {:ok,
     module: module,
     source: source,
     source_path: Path.join(root, "lib/new_you/content/login_verification_pending_copy.ex"),
     payload: Path.join(fixture_dir, @payload),
     approval: Path.join(fixture_dir, @approval)}
  end

  test "serves every exact approved EN/AF string without fallback" do
    assert Copy.available?()
    assert Copy.version() == "NEWYOU-LOGIN-VERIFICATION-PENDING-EN-AF-V1.0"

    for {key, {en, af}} <- @approved do
      assert Copy.text!(key, "en") == en
      assert Copy.text!(key, "af") == af
    end

    assert_raise KeyError, fn -> Copy.text!("identity.login.credential_failure", "en") end
    assert_raise ArgumentError, fn -> Copy.text!("identity.login.unverified", "nl") end
  end

  test "pinned files match the owner-recorded canonical digests" do
    digest = fn name ->
      :crypto.hash(:sha256, File.read!(Path.join("docs/development/fixtures", name)))
      |> Base.encode16(case: :lower)
    end

    assert digest.(@payload) ==
             "cae8376dda3759c142d16ceb2c611fa3c88b4207fc4e9d994e1f96290ff735ad"

    assert digest.(@approval) ==
             "c766d2ed40bb5fec6585c2f1df190c87f26a45db0dbfbb9b2089e8a926cc3e85"
  end

  test "a tampered or out-of-scope payload is rejected at compile time", ctx do
    approved = File.read!(ctx.payload)

    for change <- [
          &put_in(&1, ["entries", "identity.login.unverified", "en"], "UNAPPROVED"),
          &Map.put(&1, "applicability", "production"),
          &Map.put(&1, "version", "NEWYOU-LOGIN-VERIFICATION-PENDING-EN-AF-V2.0")
        ] do
      File.write!(ctx.payload, approved |> Jason.decode!() |> change.() |> Jason.encode!())

      try do
        assert_raise ArgumentError, @compile_error, fn ->
          Code.compile_string(ctx.source, ctx.source_path)
        end
      after
        File.write!(ctx.payload, approved)
      end

      refute Code.ensure_loaded?(ctx.module)
    end
  end

  test "changed approval bytes are rejected before text is embedded", ctx do
    File.write!(ctx.approval, File.read!(ctx.approval) <> "\n")

    assert_raise ArgumentError, @compile_error, fn ->
      Code.compile_string(ctx.source, ctx.source_path)
    end
  end

  test "missing, changed or withdrawn runtime artifacts stop consumption", ctx do
    Code.compile_string(ctx.source, ctx.source_path)
    assert ctx.module.available?()

    for path <- [ctx.payload, ctx.approval], change <- [:missing, :changed, :withdrawn] do
      approved = File.read!(path)

      try do
        case change do
          :missing ->
            File.rm!(path)

          :changed ->
            File.write!(path, approved <> "\n")

          :withdrawn ->
            File.write!(
              path,
              approved |> Jason.decode!() |> Map.put("status", "withdrawn") |> Jason.encode!()
            )
        end

        refute ctx.module.available?()

        assert_raise ArgumentError, fn ->
          ctx.module.text!("identity.login.unverified", "en")
        end
      after
        File.write!(path, approved)
      end

      assert ctx.module.available?()
    end
  end
end
