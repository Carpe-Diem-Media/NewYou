defmodule NewYou.DotDatabaseBindingTest do
  use ExUnit.Case, async: true
  alias NewYou.DotDatabaseBinding, as: Binding

  @tag :tmp_dir
  test "both explicit persistent bindings are distinct without changing ordinary or PROD selection",
       %{tmp_dir: directory} do
    assert Binding.load!(:dev, nil, get_env: fn _ -> nil end) == nil
    assert Binding.load!(:test, nil, get_env: fn _ -> nil end) == nil
    assert Binding.load!(:prod, nil, get_env: fn _ -> nil end) == nil

    dev = fixture(directory, :dev)
    test = fixture(directory, :test)
    assert Binding.load!(:dev, nil, dev.opts).database == "new_you_dot_dev"
    assert Binding.load!(:test, nil, test.opts).database == "new_you_dot_test"
    assert Binding.load!(:dev, nil, dev.opts).port == 55_820
    assert Binding.load!(:test, nil, test.opts).port == 55_821

    refute Binding.load!(:dev, nil, dev.opts).password ==
             Binding.load!(:test, nil, test.opts).password
  end

  @tag :tmp_dir
  test "rejects wrong profile, partial opt-in, shared/canonical/campaign and production conflicts",
       %{tmp_dir: directory} do
    f = fixture(directory, :test)

    for {env, campaign, overrides} <- [
          {:prod, nil, %{}},
          {:dev, nil, %{}},
          {:test, %{}, %{}},
          {:test, nil, %{"NEWYOU_DOT_DB_RECORD_SHA256" => nil}},
          {:test, nil, %{"NEWYOU_DOT_DB_RECORD" => nil}},
          {:test, nil, %{"NEWYOU_DISPOSABLE_TEST_ID" => ""}},
          {:test, nil, %{"NEWYOU_EXECUTION_LANE" => "dot"}},
          {:test, nil, %{"TEST_DATABASE_PORT" => "55433"}},
          {:test, nil, %{"DATABASE_URL" => "not-a-real-credential"}},
          {:test, nil, %{"PHX_SERVER" => "true"}},
          {:test, nil, %{"MIX_TEST_PARTITION" => "1"}}
        ] do
      assert_raise ArgumentError, ~r/Dot persistent database binding/, fn ->
        Binding.load!(
          env,
          campaign,
          Keyword.put(f.opts, :get_env, lookup(Map.merge(f.values, overrides)))
        )
      end
    end
  end

  @tag :tmp_dir
  test "rejects ambient provider, campaign and Sentry credentials even with a valid private binding",
       %{tmp_dir: directory} do
    f = fixture(directory, :dev)

    for key <- ~w(NEW_YOU_PAYSTACK_TEST_ENABLED NEWYOU_PAYSTACK_RESTRICTED_KEY PAYSTACK_SECRET_KEY
                  NEWYOU_SENTRY_DSN SENTRY_AUTH_TOKEN COMMUNICATIONS_ENVELOPE_KEYS_JSON
                  NEWYOU_CAMPAIGN_RECORD DEVCORE_CAMPAIGN_AUTHORIZATION_ID) do
      opts = Keyword.put(f.opts, :environment, %{key => "synthetic-placeholder"})

      assert_raise ArgumentError, ~r/Dot persistent database binding/, fn ->
        Binding.load!(:dev, nil, opts)
      end
    end

    assert Binding.load!(:dev, nil, Keyword.put(f.opts, :environment, %{"LANG" => "C.UTF-8"})).port ==
             55_820
  end

  @tag :tmp_dir
  test "rejects exact source, role, transport, identity or password-file mismatch", %{
    tmp_dir: directory
  } do
    f = fixture(directory, :dev)

    for changed <- [
          %{"port" => 55_820.0},
          %{"version" => 1.0},
          %{"port" => 55_821},
          %{"port" => 55_432},
          %{"host" => "localhost"},
          %{"runtime_role" => "new_you_dev"},
          %{"database" => "new_you_dot_test"},
          %{"expected_owner" => "postgres"},
          %{"marker" => "newyou-disposable:not-dot"},
          %{"project_source" => String.duplicate("f", 40)},
          %{"password_file" => f.path},
          %{"operation_id" => String.duplicate("a", 32)},
          %{"unknown" => true}
        ] do
      opts = write_record(f, Map.merge(f.record, changed))
      assert_raise ArgumentError, fn -> Binding.load!(:dev, nil, opts) end
    end

    opts = write_record(f, f.record)

    assert_raise ArgumentError, fn ->
      Binding.load!(:dev, nil, Keyword.put(opts, :state_root, "/another/profile"))
    end

    assert_raise ArgumentError, fn ->
      Binding.load!(:dev, nil, Keyword.put(opts, :authority, fn _, _ -> false end))
    end

    for {key, value} <- [host: "another-host", host: :error, uid: :error, uid: "1000", uid: 0] do
      assert_raise ArgumentError, fn ->
        Binding.load!(:dev, nil, Keyword.put(opts, key, value))
      end
    end

    File.chmod!(f.password, 0o644)
    assert_raise ArgumentError, fn -> Binding.load!(:dev, nil, opts) end
    File.chmod!(f.password, 0o600)
    File.rm!(f.password)
    File.ln_s!(f.path, f.password)
    assert_raise ArgumentError, fn -> Binding.load!(:dev, nil, opts) end
  end

  @tag :tmp_dir
  test "connection options remain tied to the exact private target", %{tmp_dir: directory} do
    f = fixture(directory, :test)
    b = Binding.load!(:test, nil, f.opts)
    opts = Binding.repo_options(b)
    assert Binding.configure_connection(opts, b) == opts

    for changed <- [
          [hostname: "localhost"],
          [port: 55_433],
          [database: "new_you_test"],
          [username: "new_you_test"],
          [password: "wrong"],
          [socket: "wrong"]
        ] do
      assert {:error, %ArgumentError{}} =
               Binding.configure_connection(Keyword.merge(opts, changed), b)
    end
  end

  @tag :tmp_dir
  test "fresh actual operation binding requires both live ancestors and the exact source", %{
    tmp_dir: directory
  } do
    f = fixture(directory, :test)
    owner = ["boot", 1234, "50"]
    launch = ["boot", 5678, "80"]

    journal = %{
      "lease" => f.record["lease_id"],
      "owner" => owner,
      "status" => "active",
      "mode" => "serial",
      "checkout" => f.record["project_root"],
      "binding" => %{"head" => f.record["project_source"], "tree" => f.record["project_tree"]},
      "operation" => %{
        "id" => f.record["operation_id"],
        "kind" => "focused",
        "phase" => "launch-intent",
        "launch" => launch
      }
    }

    allowed = &(&1 in [owner, launch])
    assert Binding.authority_binding?(Jason.encode!(journal), f.record, allowed)
    refute Binding.authority_binding?(Jason.encode!(journal), f.record, &(&1 == owner))
    refute Binding.authority_binding?(Jason.encode!(journal), f.record, &(&1 == launch))

    for changed <- [
          %{"status" => "clean"},
          %{"mode" => "parallel"},
          %{"checkout" => "/wrong"},
          %{
            "binding" => %{
              "head" => String.duplicate("9", 40),
              "tree" => f.record["project_tree"]
            }
          },
          %{"operation" => Map.put(journal["operation"], "id", String.duplicate("0", 32))},
          %{"operation" => Map.put(journal["operation"], "launch", nil)}
        ] do
      refute Binding.authority_binding?(
               Jason.encode!(Map.merge(journal, changed)),
               f.record,
               allowed
             )
    end
  end

  defp fixture(directory, env) do
    File.chmod!(directory, 0o700)
    kind = Atom.to_string(env)
    {port, digit} = if env == :dev, do: {55_820, "a"}, else: {55_821, "b"}
    name = "new_you_dot_" <> kind
    allocation = String.duplicate(digit, 32)
    path = Path.join(directory, kind <> ".run.json")
    password = Path.join(directory, kind <> ".password")
    File.write!(password, String.duplicate(digit, 64) <> "\n")
    File.chmod!(password, 0o600)
    source = {"/private/checkout", String.duplicate("c", 40), String.duplicate("d", 40)}
    {root, head, tree} = source
    {uid, 0} = System.cmd("id", ["-u"])

    record = %{
      "version" => 1,
      "allocation_id" => allocation,
      "kind" => kind,
      "project_root" => root,
      "project_source" => head,
      "project_tree" => tree,
      "host" => "127.0.0.1",
      "port" => port,
      "database" => name,
      "runtime_role" => name,
      "expected_owner" => name,
      "marker" => "newyou-dot:" <> kind <> ":" <> allocation,
      "password_file" => password,
      "lease_id" => String.duplicate("e", 32),
      "operation_id" => String.duplicate("f", 32)
    }

    f = %{
      path: path,
      password: password,
      record: record,
      source: source,
      uid: uid |> String.trim() |> String.to_integer()
    }

    opts = write_record(f, record)
    bytes = File.read!(path)
    Map.merge(f, %{opts: opts, values: values(path, bytes)})
  end

  defp write_record(f, record) do
    bytes = Jason.encode!(record)
    File.write!(f.path, bytes)
    File.chmod!(f.path, 0o600)

    [
      get_env: lookup(values(f.path, bytes)),
      source: f.source,
      uid: f.uid,
      host: "jc-kubuntu",
      state_root: Path.dirname(f.path),
      environment: %{},
      authority: fn _record, _uid -> true end
    ]
  end

  defp values(path, bytes),
    do: %{
      "NEWYOU_DOT_DB_RECORD" => path,
      "NEWYOU_DOT_DB_RECORD_SHA256" => Base.encode16(:crypto.hash(:sha256, bytes), case: :lower),
      "NEWYOU_FULL_OPERATION" => String.duplicate("f", 32)
    }

  defp lookup(values), do: &Map.get(values, &1)
end
