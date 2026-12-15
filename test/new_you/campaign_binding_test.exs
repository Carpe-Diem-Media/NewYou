defmodule NewYou.CampaignBindingTest do
  use ExUnit.Case, async: true

  alias NewYou.CampaignBinding

  @now 2_000_000_000
  @allocation String.duplicate("a", 32)
  @generation String.duplicate("b", 32)
  @commit String.duplicate("c", 40)
  @tree String.duplicate("d", 40)
  @password String.duplicate("e", 64)

  setup do
    root =
      Path.join(
        System.tmp_dir!(),
        "campaign-binding-#{System.unique_integer([:positive, :monotonic])}"
      )

    File.mkdir_p!(root)
    File.chmod!(root, 0o700)
    on_exit(fn -> File.rm_rf!(root) end)
    password_file = Path.join(root, "password")
    private_write!(password_file, @password)

    record = %{
      "version" => 1,
      "allocation_id" => @allocation,
      "generation" => @generation,
      "expires_at" => @now + 600,
      "project_source" => @commit,
      "project_tree" => @tree,
      "project_root" => root,
      "host" => "127.0.0.1",
      "port" => 55438,
      "password_file" => password_file,
      "expected_owner" => "devcore_campaign_admin",
      "database" => "new_you_campaign",
      "runtime_role" => "new_you_campaign_app",
      "marker" => "newyou-campaign:" <> @allocation
    }

    path = Path.join(root, "record.json")
    env = write_record!(path, record)
    %{root: root, path: path, password_file: password_file, record: record, env: env}
  end

  test "only complete new DEV opt-in is accepted", %{root: root, env: env} do
    assert CampaignBinding.load!(:dev, opts(%{}, root)) == nil

    for variable <- Map.keys(env) do
      assert_raise ArgumentError, fn ->
        CampaignBinding.load!(:dev, opts(Map.delete(env, variable), root))
      end
    end

    for environment <- [:test, :prod] do
      assert_raise ArgumentError, fn -> CampaignBinding.load!(environment, opts(env, root)) end
    end

    for variable <-
          ~w(DEVCORE_CAMPAIGN_MANIFEST_PATH DEVCORE_CAMPAIGN_MANIFEST_SHA256 DEVCORE_CAMPAIGN_PASSWORD_FILE DEVCORE_CAMPAIGN_AUTHORIZATION_ID) do
      assert_raise ArgumentError, fn ->
        CampaignBinding.load!(:dev, opts(Map.put(env, variable, "old"), root))
      end

      assert_raise ArgumentError, fn ->
        CampaignBinding.load!(:dev, opts(%{variable => "old"}, root))
      end
    end
  end

  test "projects the exact binding", %{root: root, env: env} do
    assert CampaignBinding.load!(:dev, opts(env, root)) == %{
             allocation_id: @allocation,
             ledger_directory: Path.join(root, "paystack-ledger-" <> @allocation),
             database: "new_you_campaign",
             runtime_role: "new_you_campaign_app",
             expected_owner: "devcore_campaign_admin",
             marker: "newyou-campaign:" <> @allocation,
             expires_at: @now + 600,
             password: @password,
             port: 55438
           }
  end

  test "copying the approved record cannot give the allocation a fresh request ledger", context do
    other = Path.join(context.root, "other")
    File.mkdir!(other)
    File.chmod!(other, 0o700)
    copy = Path.join(other, "record.json")
    private_write!(copy, File.read!(context.path))
    env = Map.put(context.env, "NEWYOU_CAMPAIGN_RECORD", copy)

    assert %{ledger_directory: directory} = CampaignBinding.load!(:dev, opts(env, context.root))
    assert directory == Path.join(context.root, "paystack-ledger-" <> @allocation)
  end

  test "requires private regular single-link record and password files", context do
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

    link = context.password_file <> ".symlink"
    File.ln_s!(context.password_file, link)
    env = write_record!(context.path, Map.put(context.record, "password_file", link))
    assert_raise ArgumentError, fn -> CampaignBinding.load!(:dev, opts(env, context.root)) end
    write_record!(context.path, context.record)

    File.chmod!(context.root, 0o755)

    assert_raise ArgumentError, fn ->
      CampaignBinding.load!(:dev, opts(context.env, context.root))
    end

    File.chmod!(context.root, 0o700)
    link = context.path <> ".symlink"
    File.ln_s!(context.path, link)

    assert_raise ArgumentError, fn ->
      CampaignBinding.load!(
        :dev,
        opts(Map.put(context.env, "NEWYOU_CAMPAIGN_RECORD", link), context.root)
      )
    end
  end

  test "rejects tampered bytes and invalid fields even with a matching digest", context do
    File.write!(context.path, Jason.encode!(context.record) <> " ")

    assert_raise ArgumentError, fn ->
      CampaignBinding.load!(:dev, opts(context.env, context.root))
    end

    for {key, value} <- [
          {"port", 55439},
          {"host", "localhost"},
          {"expires_at", @now},
          {"generation", @allocation},
          {"marker", "wrong"},
          {"database", "other"},
          {"runtime_role", "other"},
          {"expected_owner", "other"},
          {"password_file", "relative"},
          {"version", 2},
          {"extra", "value"}
        ] do
      env = write_record!(context.path, Map.put(context.record, key, value))
      assert_raise ArgumentError, fn -> CampaignBinding.load!(:dev, opts(env, context.root)) end
    end
  end

  test "requires exact clean project source", %{root: root, env: env} do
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
    for task <- ["ecto.migrate", "ecto.rollback"],
        variable <- ["NEWYOU_CAMPAIGN_RECORD", "DEVCORE_CAMPAIGN_MANIFEST_PATH"] do
      {output, status} =
        System.cmd("mix", [task, "--migrations-path", "priv/repo/migrations"],
          env: [{variable, "/nonexistent"}],
          stderr_to_stdout: true
        )

      assert status != 0
      assert output =~ "Alternate migration targets are unavailable in DevCore campaign mode"
    end
  end

  defp opts(env, root),
    do: [get_env: &Map.get(env, &1), now: @now, source: {root, @commit, @tree}]

  defp write_record!(path, record) do
    bytes = Jason.encode!(record)
    private_write!(path, bytes)

    %{
      "NEWYOU_CAMPAIGN_RECORD" => path,
      "NEWYOU_CAMPAIGN_RECORD_SHA256" => Base.encode16(:crypto.hash(:sha256, bytes), case: :lower)
    }
  end

  defp private_write!(path, contents) do
    File.write!(path, contents)
    File.chmod!(path, 0o600)
  end

  defp git!(root, args) do
    {_, 0} = System.cmd("git", args, cd: root, stderr_to_stdout: true)
  end
end
