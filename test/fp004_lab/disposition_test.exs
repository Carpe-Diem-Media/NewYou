if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.DispositionTest do
    use ExUnit.Case, async: false
    alias Ecto.Adapters.SQL.Sandbox
    alias NewYou.{FP004Lab, Repo}

    setup_all do
      FP004Lab.Fixture.migrate()
    end

    setup do
      :ok = Sandbox.checkout(Repo)
      FP004Lab.Fixture.subject()
    end

    test "disposes one family without reviving its operations or affecting a sibling", c do
      assert {:ok, first} = FP004Lab.write(c.subject, c.credentials, c.input)

      correction =
        c.input
        |> Map.put(:operation_id, Ecto.UUID.generate())
        |> Map.put(:kind, :correction)
        |> Map.put(:parent_id, first.id)

      assert {:ok, second} = FP004Lab.write(c.subject, c.credentials, correction)
      sibling = Map.put(c.input, :operation_id, Ecto.UUID.generate())
      assert {:ok, other} = FP004Lab.write(c.subject, c.credentials, sibling)
      assert {:error, :denied} = FP004Lab.dispose(c.subject, c.owner, first.id, 1)

      assert {:ok, 1} =
               FP004Lab.set_policy(c.subject, c.owner, first.id, :remove, :fixture_basis, nil, 0)

      assert :ok = FP004Lab.dispose(c.subject, c.owner, first.id, 1)

      for id <- [first.id, second.id] do
        tombstone = Ash.get!(NewYou.FP004Lab.Event, id, authorize?: false)
        assert tombstone.disposition == :disposed
        assert tombstone.value == nil
      end

      assert {:ok, :already_disposed} = FP004Lab.dispose(c.subject, c.owner, first.id, 1)

      assert {:error, :denied} =
               FP004Lab.set_policy(
                 c.subject,
                 c.owner,
                 first.id,
                 :restricted,
                 :fixture_basis,
                 Ecto.UUID.generate(),
                 1
               )

      assert {:error, :denied} = FP004Lab.write(c.subject, c.credentials, c.input)
      assert {:error, :denied} = FP004Lab.write(c.subject, c.credentials, correction)

      assert {:error, :denied} =
               FP004Lab.write(
                 c.subject,
                 c.credentials,
                 Map.merge(correction, %{operation_id: Ecto.UUID.generate(), parent_id: second.id})
               )

      assert {:ok, [remaining]} = FP004Lab.history(c.subject, c.credentials)
      assert remaining.id == other.id

      assert {:ok, later} =
               FP004Lab.write(
                 c.subject,
                 c.credentials,
                 Map.put(sibling, :operation_id, Ecto.UUID.generate())
               )

      assert later.version > second.version and later.version > other.version
    end

    test "overlapping holds defer only their family until the last release", c do
      assert {:ok, first} = FP004Lab.write(c.subject, c.credentials, c.input)

      assert {:ok, sibling} =
               FP004Lab.write(
                 c.subject,
                 c.credentials,
                 Map.put(c.input, :operation_id, Ecto.UUID.generate())
               )

      assert {:ok, 1} =
               FP004Lab.set_policy(c.subject, c.owner, first.id, :remove, :fixture_basis, nil, 0)

      assert {:ok, a} =
               FP004Lab.place_hold(
                 c.subject,
                 c.owner,
                 first.id,
                 :fixture_review,
                 Ecto.UUID.generate(),
                 DateTime.add(DateTime.utc_now(), 1, :day)
               )

      assert {:ok, b} =
               FP004Lab.place_hold(
                 c.subject,
                 c.owner,
                 first.id,
                 :fixture_review,
                 Ecto.UUID.generate(),
                 DateTime.add(DateTime.utc_now(), 1, :day)
               )

      assert {:ok, :deferred} = FP004Lab.dispose(c.subject, c.owner, first.id, 1)
      assert {:ok, [only]} = FP004Lab.history(c.subject, c.credentials)
      assert only.id == sibling.id
      assert {:error, :denied} = FP004Lab.write(c.subject, c.credentials, c.input)
      assert_edit_denied(c, first.id)
      assert :ok = FP004Lab.release_hold(c.subject, c.owner, a)
      assert :ok = FP004Lab.release_hold(c.subject, c.owner, a)
      assert {:ok, :deferred} = FP004Lab.dispose(c.subject, c.owner, first.id, 1)
      assert :ok = FP004Lab.release_hold(c.subject, c.owner, b)
      assert :ok = FP004Lab.dispose(c.subject, c.owner, first.id, 1)

      assert {:error, :denied} =
               FP004Lab.place_hold(
                 c.subject,
                 c.owner,
                 first.id,
                 :fixture_review,
                 Ecto.UUID.generate(),
                 DateTime.add(DateTime.utc_now(), 1, :day)
               )

      assert {:ok, [remaining]} = FP004Lab.history(c.subject, c.credentials)
      assert remaining.id == sibling.id
    end

    test "only current owner policy permits its exact restricted purpose", c do
      assert {:ok, first} = FP004Lab.write(c.subject, c.credentials, c.input)
      purpose = Ecto.UUID.generate()
      wrong = Ecto.UUID.generate()

      assert {:error, :denied} =
               FP004Lab.set_policy(
                 c.subject,
                 wrong,
                 first.id,
                 :restricted,
                 :fixture_basis,
                 purpose,
                 0
               )

      assert {:ok, 1} =
               FP004Lab.set_policy(
                 c.subject,
                 c.owner,
                 first.id,
                 :restricted,
                 :fixture_basis,
                 purpose,
                 0
               )

      assert {:ok, 2} =
               FP004Lab.set_policy(
                 c.subject,
                 c.owner,
                 first.id,
                 :restricted,
                 :fixture_basis,
                 purpose,
                 1
               )

      assert {:error, :denied} = FP004Lab.dispose(c.subject, c.owner, first.id, 1)
      assert {:ok, [visible]} = FP004Lab.history(c.subject, c.credentials)
      assert visible.id == first.id
      assert {:error, :denied} = FP004Lab.dispose(c.subject, wrong, first.id, 2)
      assert :ok = FP004Lab.dispose(c.subject, c.owner, first.id, 2)
      assert {:ok, []} = FP004Lab.history(c.subject, c.credentials)
      assert {:error, :denied} = FP004Lab.write(c.subject, c.credentials, c.input)
      assert_edit_denied(c, first.id)

      assert {:error, :denied} =
               FP004Lab.restricted_history(c.subject, wrong, first.id, 2, purpose)

      assert {:error, :denied} =
               FP004Lab.restricted_history(c.subject, c.owner, first.id, 1, purpose)

      assert {:error, :denied} =
               FP004Lab.restricted_history(c.subject, c.owner, first.id, 2, wrong)

      assert {:ok, [restricted]} =
               FP004Lab.restricted_history(c.subject, c.owner, first.id, 2, purpose)

      assert restricted.value == "synthetic-a"

      assert {:ok, 3} =
               FP004Lab.set_policy(c.subject, c.owner, first.id, :remove, :fixture_basis, nil, 2)

      assert {:error, :denied} =
               FP004Lab.restricted_history(c.subject, c.owner, first.id, 2, purpose)

      assert :ok = FP004Lab.dispose(c.subject, c.owner, first.id, 3)

      assert {:error, :denied} =
               FP004Lab.restricted_history(c.subject, c.owner, first.id, 2, purpose)
    end

    defp assert_edit_denied(c, leaf) do
      edit =
        Map.merge(c.input, %{
          operation_id: Ecto.UUID.generate(),
          parent_id: leaf,
          kind: :correction
        })

      assert {:error, :denied} = FP004Lab.write(c.subject, c.credentials, edit)
    end
  end
end
