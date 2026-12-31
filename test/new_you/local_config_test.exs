defmodule NewYou.LocalConfigTest do
  use ExUnit.Case, async: true

  alias NewYou.LocalConfig

  defp environment(overrides \\ %{}) do
    values =
      Map.merge(
        %{
          "DEV_DATABASE_HOST" => "127.0.0.1",
          "DEV_DATABASE_PORT" => "55432",
          "DEV_DATABASE_USERNAME" => "new_you_dev",
          "DEV_DATABASE_NAME" => "new_you_dev",
          "DEV_DATABASE_PASSWORD" => "dev-test-placeholder",
          "TEST_DATABASE_HOST" => "127.0.0.1",
          "TEST_DATABASE_PORT" => "55433",
          "TEST_DATABASE_USERNAME" => "new_you_test",
          "TEST_DATABASE_NAME" => "new_you_test",
          "TEST_DATABASE_PASSWORD" => "test-placeholder"
        },
        overrides
      )

    &Map.get(values, &1)
  end

  test "DEV and TEST have distinct deterministic database targets" do
    dev = LocalConfig.repo(:dev, environment())
    test = LocalConfig.repo(:test, environment())

    assert {dev[:hostname], dev[:port], dev[:username], dev[:database]} ==
             {"127.0.0.1", 55432, "new_you_dev", "new_you_dev"}

    assert {test[:hostname], test[:port], test[:username], test[:database]} ==
             {"127.0.0.1", 55433, "new_you_test", "new_you_test"}

    refute test[:password] == dev[:password]
  end

  test "TEST rejects DEV endpoint, role, or database even when credentials exist" do
    for {key, value} <- [
          {"TEST_DATABASE_PORT", "55432"},
          {"TEST_DATABASE_HOST", "localhost"},
          {"TEST_DATABASE_USERNAME", "new_you_dev"},
          {"TEST_DATABASE_NAME", "new_you_dev"}
        ] do
      assert_raise ArgumentError, ~r/DevCore contract/, fn ->
        LocalConfig.repo(:test, environment(%{key => value}))
      end
    end
  end

  test "missing TEST credentials never fall back to DEV or DATABASE_URL" do
    env =
      environment(%{
        "TEST_DATABASE_PASSWORD" => nil,
        "DATABASE_URL" => "ecto://new_you_dev:placeholder@127.0.0.1:55432/new_you_dev"
      })

    assert_raise ArgumentError, ~r/TEST_DATABASE_PASSWORD.*devcore-project/, fn ->
      LocalConfig.repo(:test, env)
    end
  end

  test "empty credentials and test partitions fail closed" do
    assert_raise ArgumentError, fn ->
      LocalConfig.repo(:test, environment(%{"TEST_DATABASE_PASSWORD" => ""}))
    end

    assert_raise ArgumentError, ~r/MIX_TEST_PARTITION/, fn ->
      LocalConfig.repo(:test, environment(%{"MIX_TEST_PARTITION" => "1"}))
    end
  end

  test "disposable TEST requires an explicit valid port and execution identity" do
    settings = %{
      "NEWYOU_DISPOSABLE_TEST_ID" => String.duplicate("a", 32),
      "TEST_DATABASE_PORT" => "55434"
    }

    assert LocalConfig.repo(:test, environment(settings))[:port] == 55434

    other = Map.put(settings, "TEST_DATABASE_PORT", "55439")
    assert LocalConfig.repo(:test, environment(other))[:port] == 55439

    assert LocalConfig.repo(:dev, environment(settings))[:port] == 55432

    for overrides <- [
          %{"NEWYOU_DISPOSABLE_TEST_ID" => nil},
          %{"NEWYOU_DISPOSABLE_TEST_ID" => "invalid"},
          %{"TEST_DATABASE_PORT" => "55432"},
          %{"TEST_DATABASE_PORT" => "55433"},
          %{"TEST_DATABASE_PORT" => "65536"},
          %{"TEST_DATABASE_PORT" => "55434oops"},
          %{"TEST_DATABASE_HOST" => "localhost"}
        ] do
      assert_raise ArgumentError, fn ->
        LocalConfig.repo(:test, environment(Map.merge(settings, overrides)))
      end
    end
  end

  test "disposable TEST rejects reserved PostgreSQL endpoints even with a valid execution identity" do
    for port <- [5432, 55432, 55433, 55438] do
      settings = %{
        "NEWYOU_DISPOSABLE_TEST_ID" => String.duplicate("a", 32),
        "TEST_DATABASE_PORT" => Integer.to_string(port)
      }

      assert_raise ArgumentError,
                   ~r/Disposable TEST database identity could not be verified/,
                   fn ->
                     LocalConfig.repo(:test, environment(settings))
                   end
    end
  end

  test "dual reserved pools require exact lane, lease and generation markers before runtime proof" do
    id = String.duplicate("a", 32)

    for port <- Enum.to_list(55800..55803) ++ Enum.to_list(55810..55813) ++ [55820, 55821] do
      assert_raise ArgumentError, fn ->
        LocalConfig.repo(
          :test,
          environment(%{
            "NEWYOU_DISPOSABLE_TEST_ID" => id,
            "TEST_DATABASE_PORT" => Integer.to_string(port)
          })
        )
      end
    end

    dual = %{
      "NEWYOU_DISPOSABLE_TEST_ID" => id,
      "NEWYOU_EXECUTION_LANE" => "dot",
      "NEWYOU_DUAL_LANE_LEASE" => String.duplicate("b", 32),
      "NEWYOU_DUAL_GENERATION" => String.duplicate("c", 32),
      "TEST_DATABASE_PORT" => "55800"
    }

    # This is only the expected configuration; actual connection still
    # requires the live authority helper and the database role/marker.
    assert LocalConfig.repo(:test, environment(dual))[:port] == 55800

    for override <- [
          %{"NEWYOU_EXECUTION_LANE" => "shared"},
          %{"NEWYOU_EXECUTION_LANE" => "unknown"},
          %{"NEWYOU_DUAL_LANE_LEASE" => nil},
          %{"NEWYOU_DUAL_GENERATION" => "wrong"},
          %{"NEWYOU_DISPOSABLE_TEST_ID" => nil},
          %{"TEST_DATABASE_PORT" => "55820"},
          %{"TEST_DATABASE_PORT" => "55434"}
        ] do
      assert_raise ArgumentError, fn ->
        LocalConfig.repo(:test, environment(Map.merge(dual, override)))
      end
    end

    assert LocalConfig.repo(
             :test,
             environment(Map.merge(dual, %{"NEWYOU_EXECUTION_LANE" => "shared", "TEST_DATABASE_PORT" => "55810"}))
           )[:port] == 55810

    assert_raise ArgumentError, fn -> LocalConfig.repo(:dev, environment(dual)) end
  end

  test "primary checkout uses only 4220" do
    assert LocalConfig.port(false, nil) == 4220
    assert LocalConfig.port(false, "4220") == 4220
    assert_raise ArgumentError, fn -> LocalConfig.port(false, "4221") end
  end

  test "worktree requires an explicit port in 4221 through 4239" do
    for port <- 4221..4239 do
      assert LocalConfig.port(true, Integer.to_string(port)) == port
    end

    for port <- [nil, "", "4220", "4240", "4221oops"] do
      assert_raise ArgumentError, fn -> LocalConfig.port(true, port) end
    end
  end
end
