defmodule NewYou.CampaignBindingTest do
  use ExUnit.Case, async: true

  alias NewYou.CampaignBinding

  @now 2_000_000_000
  @authorization "https://github.com/Carpe-Diem-Media/devcore-project/issues/123#issuecomment-456"
  @allocation String.duplicate("a", 32)
  @generation String.duplicate("b", 32)
  @commit String.duplicate("c", 40)
  @tree String.duplicate("d", 40)
  @password String.duplicate("e", 64)
  @variables ~w(DEVCORE_CAMPAIGN_MANIFEST_PATH DEVCORE_CAMPAIGN_MANIFEST_SHA256 DEVCORE_CAMPAIGN_PASSWORD_FILE DEVCORE_CAMPAIGN_AUTHORIZATION_ID)

  setup do
    root =
      Path.join(
        System.tmp_dir!(),
        "campaign-binding-#{System.unique_integer([:positive, :monotonic])}"
      )

    File.mkdir_p!(root)
    File.chmod!(root, 0o700)
    on_exit(fn -> File.rm_rf!(root) end)

    secret_root = Path.join(root, "campaign-secrets-" <> @allocation)
    File.mkdir!(secret_root)
    File.chmod!(secret_root, 0o700)
    password_file = Path.join(secret_root, "app-password")
    private_write!(password_file, @password)

    manifest = %{
      "version" => 1,
      "allocation_id" => @allocation,
      "generation" => @generation,
      "issued_at" => @now - 60,
      "expires_at" => @now + 600,
      "devcore_source" => String.duplicate("f", 40),
      "devcore_root" => "/tmp/devcore-project",
      "project_source" => @commit,
      "project_tree" => @tree,
      "project_root" => root,
      "executable_sha256" => String.duplicate("1", 64),
      "image_id" => "sha256:" <> String.duplicate("2", 64),
      "container_name" => "devcore-campaign-" <> @generation,
      "volume_name" => "devcore-campaign-" <> @allocation,
      "port" => 55438,
      "admin_file" => Path.join(secret_root, "admin-password"),
      "app_file" => password_file,
      "expected_owner" => "devcore_campaign_admin",
      "database" => "new_you_campaign",
      "runtime_role" => "new_you_campaign_app",
      "marker" => "newyou-campaign:" <> @allocation
    }

    envelope = %{
      "version" => 1,
      "state" => "in_use",
      "manifest" => manifest,
      "manifest_sha256" => digest(manifest),
      "approval" => %{
        "author" => "JCSchoeman96",
        "url" => @authorization,
        "verified_at" => @now - 10
      }
    }

    run_intent = %{
      "version" => 1,
      "action" => "run",
      "manifest_sha256" => digest(manifest),
      "allocation_id" => @allocation,
      "generation" => @generation,
      "argv" => ["/usr/bin/mix", "ecto.migrate"],
      "expires_at" => @now + 120
    }

    envelope =
      Map.merge(envelope, %{
        "run_intent" => run_intent,
        "run_approval" => %{
          "author" => "JCSchoeman96",
          "url" => @authorization <> "7",
          "intent_sha256" => digest(run_intent),
          "verified_at" => @now - 5
        }
      })

    path = Path.join(root, "campaign-registry.json")
    write_envelope!(path, envelope)

    env = %{
      "DEVCORE_CAMPAIGN_MANIFEST_PATH" => path,
      "DEVCORE_CAMPAIGN_MANIFEST_SHA256" => digest(manifest),
      "DEVCORE_CAMPAIGN_PASSWORD_FILE" => password_file,
      "DEVCORE_CAMPAIGN_AUTHORIZATION_ID" => @authorization,
      "DEVCORE_VERIFY_GENERATION" => @generation
    }

    %{
      root: root,
      path: path,
      password_file: password_file,
      manifest: manifest,
      envelope: envelope,
      env: env
    }
  end

  test "returns nil only when the campaign variables are absent", %{root: root, env: env} do
    assert CampaignBinding.load!(:dev, opts(%{}, root)) == nil

    for variable <- @variables do
      assert_raise ArgumentError, fn ->
        CampaignBinding.load!(:dev, opts(Map.delete(env, variable), root))
      end
    end

    for environment <- [:test, :prod] do
      assert_raise ArgumentError, fn -> CampaignBinding.load!(environment, opts(env, root)) end
    end
  end

  test "projects the approved test binding", %{root: root, env: env} do
    assert CampaignBinding.load!(:dev, opts(env, root)) == %{
             database: "new_you_campaign",
             runtime_role: "new_you_campaign_app",
             expected_owner: "devcore_campaign_admin",
             marker: "newyou-campaign:" <> @allocation,
             expires_at: @now + 120,
             password: @password,
             port: 55438
           }
  end

  test "requires private regular single-link envelope and password files", context do
    for file <- [context.path, context.password_file] do
      File.chmod!(file, 0o644)

      assert_raise ArgumentError, fn ->
        CampaignBinding.load!(:dev, opts(context.env, context.root))
      end

      File.chmod!(file, 0o600)

      link = file <> ".link"
      File.ln!(file, link)

      assert_raise ArgumentError, fn ->
        CampaignBinding.load!(:dev, opts(context.env, context.root))
      end

      File.rm!(link)
    end

    for {variable, file} <- [
          {"DEVCORE_CAMPAIGN_MANIFEST_PATH", context.path},
          {"DEVCORE_CAMPAIGN_PASSWORD_FILE", context.password_file}
        ] do
      link = file <> ".symlink"
      File.ln_s!(file, link)
      env = Map.put(context.env, variable, link)
      assert_raise ArgumentError, fn -> CampaignBinding.load!(:dev, opts(env, context.root)) end
    end
  end

  test "rejects mismatched projection, authorization and manifest digest", context do
    for {key, value} <- [
          {"DEVCORE_CAMPAIGN_PASSWORD_FILE", Path.join(context.root, "other")},
          {"DEVCORE_VERIFY_GENERATION", @allocation},
          {"DEVCORE_CAMPAIGN_AUTHORIZATION_ID", @authorization <> "0"},
          {"DEVCORE_CAMPAIGN_MANIFEST_SHA256", String.duplicate("0", 64)}
        ] do
      env = Map.put(context.env, key, value)
      assert_raise ArgumentError, fn -> CampaignBinding.load!(:dev, opts(env, context.root)) end
    end

    write_envelope!(
      context.path,
      Map.put(context.envelope, "manifest_sha256", String.duplicate("0", 64))
    )

    assert_raise ArgumentError, fn ->
      CampaignBinding.load!(:dev, opts(context.env, context.root))
    end
  end

  test "rejects a different port and invalid or expired envelope", context do
    for {key, value} <- [{"port", 55439}, {"expires_at", @now}, {"issued_at", @now + 1}] do
      manifest = Map.put(context.manifest, key, value)

      envelope = %{
        context.envelope
        | "manifest" => manifest,
          "manifest_sha256" => digest(manifest)
      }

      write_envelope!(context.path, envelope)
      env = Map.put(context.env, "DEVCORE_CAMPAIGN_MANIFEST_SHA256", digest(manifest))
      assert_raise ArgumentError, fn -> CampaignBinding.load!(:dev, opts(env, context.root)) end
    end

    for envelope <- [
          %{context.envelope | "state" => "available"},
          Map.update!(context.envelope, "approval", &Map.put(&1, "verified_at", @now + 1)),
          Map.update!(context.envelope, "approval", &Map.put(&1, "author", "other"))
        ] do
      write_envelope!(context.path, envelope)

      assert_raise ArgumentError, fn ->
        CampaignBinding.load!(:dev, opts(context.env, context.root))
      end
    end
  end

  test "requires the exact clean project source", %{root: root, env: env} do
    for source <- [
          nil,
          {root, String.duplicate("0", 40), @tree},
          {root, @commit, String.duplicate("0", 40)},
          {root <> "-other", @commit, @tree}
        ] do
      assert_raise ArgumentError, fn ->
        CampaignBinding.load!(:dev, Keyword.put(opts(env, root), :source, source))
      end
    end
  end

  test "requires a matching unexpired run receipt", context do
    for envelope <- [
          Map.delete(context.envelope, "run_approval"),
          put_in(context.envelope, ["run_approval", "intent_sha256"], String.duplicate("0", 64)),
          update_in(context.envelope, ["run_intent"], &Map.put(&1, "expires_at", @now))
        ] do
      write_envelope!(context.path, envelope)

      assert_raise ArgumentError, fn ->
        CampaignBinding.load!(:dev, opts(context.env, context.root))
      end
    end
  end

  test "rejects an approved command containing a control byte", context do
    intent = %{context.envelope["run_intent"] | "argv" => ["/usr/bin/mix", "a\x1fb"]}

    envelope =
      context.envelope
      |> Map.put("run_intent", intent)
      |> put_in(["run_approval", "intent_sha256"], digest(intent))

    write_envelope!(context.path, envelope)

    assert_raise ArgumentError, fn ->
      CampaignBinding.load!(:dev, opts(context.env, context.root))
    end
  end

  test "matches the producer's compact UTF-8 digest for Unicode paths" do
    assert CampaignBinding.manifest_digest(%{
             "project_root" => "/tmp/é/雪/😀",
             "generation" => "synthetic",
             "argv" => ["/tmp/misé", "ecto.migrate"]
           }) == "02e3edbed655fc02e57a494e61ee61e8f3c058c7a757c51e241f07b548267b7c"
  end

  test "checks tracked bytes without executing a configured Git clean filter", %{root: root} do
    checkout = Path.join(root, "checkout")
    File.mkdir!(checkout)
    git!(checkout, ["init", "--quiet"])
    File.write!(Path.join(checkout, ".gitattributes"), "source.txt filter=campaign\n")
    source = Path.join(checkout, "source.txt")
    File.write!(source, "approved\n")
    git!(checkout, ["add", "."])

    git!(checkout, [
      "-c",
      "user.name=Campaign proof",
      "-c",
      "user.email=campaign@example.test",
      "-c",
      "core.hooksPath=/dev/null",
      "commit",
      "--quiet",
      "--no-gpg-sign",
      "-m",
      "synthetic"
    ])

    git!(checkout, ["config", "filter.campaign.clean", "touch filter-ran; cat"])
    assert {^checkout, _, _} = CampaignBinding.source_identity(checkout)
    File.write!(source, "changed\n")
    assert :error = CampaignBinding.source_identity(checkout)
    refute File.exists?(Path.join(checkout, "filter-ran"))
  end

  test "Mix passes migration override flags to the campaign guard" do
    for task <- ["ecto.migrate", "ecto.rollback"] do
      {output, status} =
        System.cmd("mix", [task, "--migrations-path", "priv/repo/migrations"],
          env: [{"DEVCORE_CAMPAIGN_MANIFEST_PATH", "/nonexistent"}],
          stderr_to_stdout: true
        )

      assert status != 0
      assert output =~ "Alternate migration targets are unavailable in DevCore campaign mode"
    end
  end

  defp opts(env, root) do
    [get_env: &Map.get(env, &1), now: @now, source: {root, @commit, @tree}, state_root: root]
  end

  defp digest(manifest) do
    manifest
    |> Enum.sort()
    |> Jason.OrderedObject.new()
    |> Jason.encode!()
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end

  defp write_envelope!(path, envelope), do: private_write!(path, Jason.encode!(envelope))

  defp private_write!(path, contents) do
    File.write!(path, contents)
    File.chmod!(path, 0o600)
  end

  defp git!(root, args) do
    {_, 0} = System.cmd("git", args, cd: root, stderr_to_stdout: true)
  end
end
