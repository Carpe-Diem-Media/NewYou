defmodule NewYou.BootstrapTest do
  use NewYou.DataCase, async: true

  test "the OTP application and its one repo start" do
    assert {:new_you, _, _} = List.keyfind(Application.started_applications(), :new_you, 0)
    assert Process.whereis(NewYou.Supervisor)
    assert Process.whereis(NewYou.Repo)

    assert {NewYou.Persistence, persistence_pid, :supervisor, [NewYou.Persistence]} =
             List.keyfind(Supervisor.which_children(NewYou.Supervisor), NewYou.Persistence, 0)

    assert {Oban, oban_pid, :supervisor, [Oban]} =
             List.keyfind(Supervisor.which_children(persistence_pid), Oban, 0)

    assert is_pid(oban_pid)
    assert Application.fetch_env!(:new_you, :ecto_repos) == [NewYou.Repo]

    assert Application.fetch_env!(:new_you, :ash_domains) == [
             NewYou.Programmes,
             NewYou.Analytics,
             NewYou.Communications,
             NewYou.Commerce,
             NewYou.Content,
             NewYou.Entitlements,
             NewYou.Temperament,
             NewYou.Health,
             NewYou.Safety,
             NewYou.Identity,
             NewYou.Learning,
             NewYou.Audit,
             NewYou.Privacy
           ]
  end

  test "the real connection uses the TEST cluster, role and database without CREATEDB" do
    assert Mix.env() == :test
    config = NewYou.Repo.config()
    disposable_id = System.get_env("NEWYOU_DISPOSABLE_TEST_ID")

    expected_port =
      if disposable_id,
        do: String.to_integer(System.fetch_env!("TEST_DATABASE_PORT")),
        else: 55433

    assert {config[:hostname], config[:port], config[:username], config[:database]} ==
             {"127.0.0.1", expected_port, "new_you_test", "new_you_test"}

    refute config[:url]

    result =
      Ecto.Adapters.SQL.query!(
        NewYou.Repo,
        """
        SELECT current_database(), current_user, inet_server_port(), rolcreatedb, rolsuper,
               rolcreaterole, rolreplication, rolbypassrls
        FROM pg_roles WHERE rolname = current_user
        """,
        []
      )

    assert result.rows == [
             ["new_you_test", "new_you_test", 5432, false, false, false, false, false]
           ]

    if disposable_id do
      marker =
        NewYou.Repo.query!(
          "SELECT shobj_description(oid, 'pg_database') FROM pg_database WHERE datname = current_database()",
          []
        )

      assert marker.rows == [["newyou-disposable:" <> disposable_id]]
    end
  end

  test "the generated Ash functions migration has been applied" do
    result =
      Ecto.Adapters.SQL.query!(
        NewYou.Repo,
        "SELECT ash_elixir_or(NULL::boolean, true), version FROM schema_migrations WHERE version = 20261022104847",
        []
      )

    assert result.rows == [[true, 20_261_022_104_847]]
  end

  test "tests do not serve Tidewave, start an HTTP listener or implicitly enable public entry" do
    refute NewYouWeb.Endpoint.config(:server)
    refute Code.ensure_loaded?(Tidewave)
    conn = Phoenix.ConnTest.build_conn() |> NewYouWeb.Endpoint.call([])
    assert conn.status == 404
  end
end
