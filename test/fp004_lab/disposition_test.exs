if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.DispositionTest do
    use ExUnit.Case, async: false
    alias Ecto.Adapters.SQL.Sandbox
    alias NewYou.{FP004Lab, Repo}

    setup_all do
      FP004Lab.Fixture.migrate()
    end

    setup do
      :ok = Sandbox.checkout(Repo, sandbox: false)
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

      assert_family(c, [first, second], :disposed, 1)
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

      correction =
        Map.merge(c.input, %{
          kind: :correction,
          parent_id: first.id,
          operation_id: Ecto.UUID.generate()
        })

      assert {:ok, child} = FP004Lab.write(c.subject, c.credentials, correction)
      members = [first, child]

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

      assert_family(c, members, :protected, nil)

      assert {:error, :denied} = FP004Lab.write(c.subject, c.credentials, correction)
      assert_edit_denied(c, child.id)

      assert {:ok, b} =
               FP004Lab.place_hold(
                 c.subject,
                 c.owner,
                 first.id,
                 :fixture_review,
                 Ecto.UUID.generate(),
                 DateTime.add(DateTime.utc_now(), 1, :day)
               )

      assert_family(c, members, :protected, nil)
      assert {:ok, :deferred} = FP004Lab.dispose(c.subject, c.owner, first.id, 1)
      assert_family(c, members, :deferred, 1)
      assert {:ok, [only]} = FP004Lab.history(c.subject, c.credentials)
      assert only.id == sibling.id
      assert {:error, :denied} = FP004Lab.write(c.subject, c.credentials, c.input)
      assert_edit_denied(c, child.id)

      assert {:ok, 1} =
               FP004Lab.set_policy(
                 c.subject,
                 c.owner,
                 sibling.id,
                 :remove,
                 :fixture_basis,
                 nil,
                 0
               )

      assert :ok = FP004Lab.dispose(c.subject, c.owner, sibling.id, 1)
      assert_family(c, [sibling], :disposed, 1)
      assert :ok = FP004Lab.release_hold(c.subject, c.owner, a)
      assert_family(c, members, :deferred, 1)
      assert :ok = FP004Lab.release_hold(c.subject, c.owner, a)
      assert_family(c, members, :deferred, 1)
      assert {:ok, :deferred} = FP004Lab.dispose(c.subject, c.owner, first.id, 1)
      assert_family(c, members, :deferred, 1)
      assert :ok = FP004Lab.release_hold(c.subject, c.owner, b)
      assert_family(c, members, :deferred, 1)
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

      assert_family(c, members, :disposed, 1)
      assert {:ok, :already_disposed} = FP004Lab.dispose(c.subject, c.owner, first.id, 1)

      assert {:error, :denied} =
               FP004Lab.write(c.subject, c.credentials, %{correction | value: "synthetic-b"})

      assert_family(c, members, :disposed, 1)
    end

    test "only current owner policy permits its exact restricted purpose", c do
      assert {:ok, first} = FP004Lab.write(c.subject, c.credentials, c.input)

      edit =
        Map.merge(c.input, %{
          kind: :correction,
          parent_id: first.id,
          operation_id: Ecto.UUID.generate(),
          value: "synthetic-b"
        })

      assert {:ok, child} = FP004Lab.write(c.subject, c.credentials, edit)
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
      assert_family(c, [first, child], :protected, nil)
      assert {:error, :denied} = FP004Lab.write(c.subject, c.credentials, edit)
      assert_edit_denied(c, child.id)
      assert {:error, :denied} = FP004Lab.dispose(c.subject, wrong, first.id, 2)
      assert :ok = FP004Lab.dispose(c.subject, c.owner, first.id, 2)
      assert {:ok, []} = FP004Lab.history(c.subject, c.credentials)
      assert {:error, :denied} = FP004Lab.write(c.subject, c.credentials, c.input)
      assert_edit_denied(c, child.id)
      assert_family(c, [first, child], :restricted, 2)

      assert {:error, :denied} =
               FP004Lab.restricted_history(c.subject, wrong, first.id, 2, purpose)

      assert {:error, :denied} =
               FP004Lab.restricted_history(c.subject, c.owner, first.id, 1, purpose)

      assert {:error, :denied} =
               FP004Lab.restricted_history(c.subject, c.owner, first.id, 2, wrong)

      assert {:ok, [restricted, correction]} =
               FP004Lab.restricted_history(c.subject, c.owner, first.id, 2, purpose)

      assert {restricted.value, correction.value} == {"synthetic-a", "synthetic-b"}

      assert {:ok, 3} =
               FP004Lab.set_policy(c.subject, c.owner, first.id, :remove, :fixture_basis, nil, 2)

      assert {:error, :denied} =
               FP004Lab.restricted_history(c.subject, c.owner, first.id, 2, purpose)

      assert :ok = FP004Lab.dispose(c.subject, c.owner, first.id, 3)
      assert_family(c, [first, child], :disposed, 3)

      assert {:error, :denied} =
               FP004Lab.restricted_history(c.subject, c.owner, first.id, 2, purpose)
    end

    test "PostgreSQL rejects missing disposition metadata", c do
      assert {:ok, event} = FP004Lab.write(c.subject, c.credentials, c.input)

      for {state, version, value} <- [
            {"protected", 1, event.value},
            {"deferred", nil, event.value},
            {"disposed", 1, nil}
          ] do
        assert {:error,
                %Postgrex.Error{
                  postgres: %{code: :check_violation, constraint: "fp004_lab_disposition"}
                }} =
                 Repo.query(
                   "UPDATE fp004_lab_events SET disposition = $1, disposition_version = $2, value = $3 WHERE id = $4",
                   [state, version, value, Ecto.UUID.dump!(event.id)]
                 )
      end

      assert_family(c, [event], :active, nil)
    end

    defp assert_family(c, [root | _] = members, state, version) do
      assert {:ok, history} = FP004Lab.history(c.subject, c.credentials)

      assert {:error, :denied} =
               FP004Lab.restricted_history(c.subject, c.owner, root.id, version, nil)

      for member <- members do
        row = Ash.get!(FP004Lab.Event, member.id, authorize?: false)
        assert row.disposition == state
        assert row.disposition_version == version
        assert Enum.any?(history, &(&1.id == row.id)) == (state == :active)

        if state == :disposed do
          assert is_nil(row.value) and is_nil(row.field) and is_nil(row.activation_id)
          assert %DateTime{} = row.disposed_at

          linkage =
            ~w(id subject_id operation_id parent_id kind source version effective_at operation_at recorded_at reviewed_generation session_ref right_ref purpose_ref)a

          assert Map.take(row, linkage) == Map.take(member, linkage)

          assert Enum.sort(FP004Lab.Event.__schema__(:fields)) ==
                   Enum.sort(
                     linkage ++
                       [
                         :value,
                         :field,
                         :activation_id,
                         :disposition,
                         :disposition_version,
                         :disposed_at
                       ]
                   )
        else
          assert is_nil(row.disposed_at)
          assert {row.value, row.field} == {member.value, member.field}
        end
      end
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
