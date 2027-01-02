alias NewYou.Repo

:test = Mix.env()
System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
:ok = NewYou.LocalConfig.verify_disposable_test!(NewYou.LocalConfig.repo(:test))
[path] = Path.wildcard("priv/repo/migrations/*_well641_profile_choice.exs")
version = path |> Path.basename() |> String.split("_", parts: 2) |> hd() |> String.to_integer()

versions =
  Path.wildcard("priv/repo/migrations/*.exs")
  |> Enum.map(fn file ->
    file |> Path.basename() |> String.split("_", parts: 2) |> hd() |> String.to_integer()
  end)
  |> Enum.sort()

^versions = Enum.uniq(versions)
prefix = Enum.filter(versions, &(&1 < version))
predecessor = List.last(prefix)
true = is_integer(predecessor)
expected = prefix ++ [version]
^expected = versions
Mix.Task.run("ecto.migrate", ["--to", Integer.to_string(predecessor), "--quiet"])
Mix.Task.run("app.start")

migration = NewYou.Repo.Migrations.Well641ProfileChoice

attempt_down = fn ->
  try do
    Ecto.Migrator.down(Repo, version, migration, log: false)
    false
  rescue
    error in Postgrex.Error ->
      error.postgres.code == :check_violation and
        String.contains?(
          error.postgres.message,
          "profile choice downgrade would lose explicit choice or revive retained history"
        )

    error in RuntimeError ->
      String.contains?(
        Exception.message(error),
        "profile choice downgrade would lose explicit choice or revive retained history"
      )
  end
end

seed =
  Ecto.Adapters.SQL.Sandbox.unboxed_run(Repo, fn ->
    applied = fn ->
      Repo.query!("SELECT version FROM schema_migrations ORDER BY version").rows |> List.flatten()
    end

    ^prefix = applied.()

    # Old populated schema only: actual legacy row shapes with generated fictional
    # recipient/source IDs. The highest integer ledger event, not wall clock,
    # determines incumbent. No private questionnaire or participant source.
    [[first], [second]] = Repo.query!("SELECT uuid_generate_v7() FROM generate_series(1,2)").rows

    insert_declaration = fn recipient ->
      [[id]] =
        Repo.query!(
          """
          INSERT INTO temperament_declarations(recipient_id,purchase_id,operation_id,origin,"primary")
            VALUES ($1,uuid_generate_v7(),uuid_generate_v7(),'self_reported','blue') RETURNING id
          """,
          [recipient]
        ).rows

      id
    end

    a = insert_declaration.(first)
    b = insert_declaration.(first)
    c = insert_declaration.(second)

    insert_selection = fn recipient, declaration, days ->
      [[id]] =
        Repo.query!(
          """
          INSERT INTO temperament_profile_selections(recipient_id,operation_id,declaration_id,selected_at)
          VALUES ($1,uuid_generate_v7(),$2,now()-make_interval(days=>$3)) RETURNING id
          """,
          [recipient, declaration, days]
        ).rows

      id
    end

    earlier = insert_selection.(first, a, 0)
    incumbent = insert_selection.(first, b, 10)
    other = insert_selection.(second, c, 0)
    true = incumbent > earlier

    legacy_rows = fn ->
      Repo.query!(
        "SELECT id,recipient_id,operation_id,declaration_id,selected_at FROM temperament_profile_selections ORDER BY id"
      ).rows
    end

    retained = legacy_rows.()

    current = fn ->
      Repo.query!("SELECT recipient_id,selection_id FROM temperament_current_profile_selections").rows
      |> Map.new(fn [r, i] -> {r, i} end)
    end

    prior_current = %{first => incumbent, second => other}

    [^version] = Ecto.Migrator.run(Repo, :up, to: version, log: false)
    ^expected = applied.()
    ^retained = legacy_rows.()
    ^prior_current = current.()

    [[3]] =
      Repo.query!(
        "SELECT count(*) FROM temperament_profile_selections WHERE choice_kind='legacy'"
      ).rows

    # Guarded safe down/up preserves exact legacy history and pointer backfill.
    :ok = Ecto.Migrator.down(Repo, version, migration, log: false)
    ^prefix = applied.()
    ^retained = legacy_rows.()
    [^version] = Ecto.Migrator.run(Repo, :up, to: version, log: false)
    ^expected = applied.()
    ^retained = legacy_rows.()
    ^prior_current = current.()

    # Storage rejection is distinct from native owner authorization.
    rejected = fn query, params, reason ->
      {:error, %Postgrex.Error{postgres: %{code: ^reason}}} = Repo.query(query, params)
    end

    rejected.(
      """
      INSERT INTO temperament_profile_selections(recipient_id,operation_id,choice_kind)
      VALUES ($1,uuid_generate_v7(),'digital')
      """,
      [first],
      :check_violation
    )

    rejected.(
      """
      INSERT INTO temperament_profile_selections(recipient_id,operation_id,declaration_id,choice_kind)
      VALUES ($1,uuid_generate_v7(),$2,'legacy')
      """,
      [first, c],
      :foreign_key_violation
    )

    rejected.(
      """
      INSERT INTO temperament_profile_selections(recipient_id,operation_id,declaration_id,choice_kind)
      VALUES ($1,uuid_generate_v7(),$2,'keep')
      """,
      [first, a],
      :check_violation
    )

    rejected.(
      "UPDATE temperament_current_profile_selections SET selection_id=$1 WHERE recipient_id=$2",
      [earlier, first],
      :check_violation
    )

    rejected.(
      "DELETE FROM temperament_current_profile_selections WHERE recipient_id=$1",
      [first],
      :check_violation
    )

    ^prior_current = current.()
    ^retained = legacy_rows.()

    %{
      first: first,
      second: second,
      earlier: earlier,
      other: other,
      selected_source: b,
      prior_current: prior_current,
      retained: retained
    }
  end)

# Run the exact actual committed neutral TEST owner fixture from the focused
# proof, not the raw seeded legacy rows. All current heads match their latest
# ledger row here; only an actual retained tagged event/binding can deny down.
ExUnit.start(autorun: false)
Code.require_file("test/new_you/temperament/explicit_profile_choice_test.exs")

:ok =
  NewYou.Temperament.ExplicitProfileChoiceTest.prove_tagged_down_refusal(attempt_down, expected)

IO.puts("WELL641_TAGGED_OWNER_DOWN_REFUSAL_PASS")

Ecto.Adapters.SQL.Sandbox.unboxed_run(Repo, fn ->
  %{
    first: first,
    second: second,
    earlier: earlier,
    other: other,
    selected_source: b,
    prior_current: prior_current,
    retained: retained
  } = seed

  applied = fn ->
    Repo.query!("SELECT version FROM schema_migrations ORDER BY version").rows |> List.flatten()
  end

  current = fn ->
    Repo.query!("SELECT recipient_id,selection_id FROM temperament_current_profile_selections").rows
    |> Map.new(fn [r, i] -> {r, i} end)
  end

  rejected = fn query, params, reason ->
    {:error, %Postgrex.Error{postgres: %{code: ^reason}}} = Repo.query(query, params)
  end

  ^expected = applied.()
  ^prior_current = current.()

  ^retained =
    Repo.query!(
      "SELECT id,recipient_id,operation_id,declaration_id,selected_at FROM temperament_profile_selections ORDER BY id"
    ).rows

  [[0]] =
    Repo.query!(
      "SELECT count(*) FROM temperament_profile_selections WHERE choice_kind <> 'legacy'"
    ).rows

  [[0]] = Repo.query!("SELECT count(*) FROM temperament_profile_choice_bindings").rows

  # Delete only the currently selected source: current pointer disappears but
  # independently retained earlier history never becomes a new current choice.
  Repo.query!("DELETE FROM temperament_declarations WHERE id=$1", [b])
  %{^second => ^other} = remaining = current.()
  1 = map_size(remaining)

  [[^earlier]] =
    Repo.query!("SELECT id FROM temperament_profile_selections WHERE recipient_id=$1", [first]).rows

  rejected.(
    "INSERT INTO temperament_current_profile_selections(recipient_id,selection_id) VALUES ($1,$2)",
    [first, earlier],
    :check_violation
  )

  ^remaining = current.()

  true = attempt_down.()
  ^expected = applied.()
  ^remaining = current.()
  IO.puts("WELL641_POPULATED_MIGRATION_NO_FALLBACK_PASS")
end)
