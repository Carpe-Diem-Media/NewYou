if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.CoreTest do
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

    test "owner revision follows accepted history and remains stable on a reread", c do
      read = fn ->
        Repo.transact(fn -> FP004Lab.fixture_basis(c.subject, c.credentials) end)
      end

      assert {:ok, first} = FP004Lab.write(c.subject, c.credentials, c.input)
      first_id = first.id
      first_version = first.version
      assert {:ok, {generation, {^first_version, [^first_id]}}} = read.()

      next = %{c.input | operation_id: Ecto.UUID.generate(), value: "synthetic-b"}
      assert {:ok, second} = FP004Lab.write(c.subject, c.credentials, next)
      second_id = second.id
      second_version = second.version
      assert second_version > first_version

      assert {:ok, {^generation, {^second_version, [^first_id, ^second_id]}} = basis} = read.()
      assert {:ok, ^basis} = read.()
    end

    test "writes, replays, and retains corrected and retracted history", c do
      op = Ecto.UUID.generate()

      input = %{
        operation_id: op,
        kind: :observation,
        value: "synthetic-a",
        effective_at: ~U[2026-01-01 00:00:00Z]
      }

      assert {:ok, first} = FP004Lab.write(c.subject, c.credentials, input)
      assert {:ok, replay} = FP004Lab.write(c.subject, c.credentials, input)
      assert replay.id == first.id
      assert {:error, _} = FP004Lab.write(c.subject, c.credentials, Map.delete(input, :value))

      assert {:error, _} =
               FP004Lab.write(c.subject, c.credentials, Map.put(input, :extra, "changed"))

      assert {:error, _} = FP004Lab.history(Ecto.UUID.generate(), c.credentials)
      assert {:ok, []} = Ash.read(NewYou.FP004Lab.Event, authorize?: true)

      assert {:error, _} =
               FP004Lab.write(c.subject, c.credentials, %{input | value: "synthetic-b"})

      assert {:ok, correction} =
               FP004Lab.write(
                 c.subject,
                 c.credentials,
                 %{
                   input
                   | operation_id: Ecto.UUID.generate(),
                     kind: :correction,
                     value: "synthetic-b"
                 }
                 |> Map.put(:parent_id, first.id)
               )

      assert {:ok, retract} =
               FP004Lab.write(
                 c.subject,
                 c.credentials,
                 %{
                   input
                   | operation_id: Ecto.UUID.generate(),
                     kind: :retraction,
                     value: nil
                 }
                 |> Map.put(:parent_id, correction.id)
               )

      assert {:ok, history} = FP004Lab.history(c.subject, c.credentials)
      assert Enum.map(history, & &1.id) == [first.id, correction.id, retract.id]
    end

    test "retraction withdraws a parent without making a new assertion", c do
      assert {:ok, first} = FP004Lab.write(c.subject, c.credentials, c.input)

      withdrawal = %{
        operation_id: Ecto.UUID.generate(),
        effective_at: c.input.effective_at,
        parent_id: first.id,
        kind: :retraction
      }

      assert {:error, :denied} =
               FP004Lab.write(
                 c.subject,
                 c.credentials,
                 Map.put(withdrawal, :value, "synthetic-b")
               )

      assert {:ok, retired} = FP004Lab.write(c.subject, c.credentials, withdrawal)
      assert is_nil(retired.value) and retired.parent_id == first.id

      assert {:ok, replay} =
               FP004Lab.write(c.subject, c.credentials, Map.put(withdrawal, :value, nil))

      assert replay.id == retired.id
      assert {:ok, [original, ^replay]} = FP004Lab.history(c.subject, c.credentials)
      assert original.id == first.id and original.value == first.value
      assert original.session_ref == first.session_ref and original.right_ref == first.right_ref
      assert original.purpose_ref == first.purpose_ref and original.source == first.source
      assert replay.reviewed_generation == original.reviewed_generation
    end

    test "review invalidation and suppression deny writes, reads and replay", c do
      input = %{
        operation_id: Ecto.UUID.generate(),
        kind: :observation,
        value: "synthetic",
        effective_at: ~U[2026-01-01 00:00:00Z]
      }

      assert {:ok, _} = FP004Lab.write(c.subject, c.credentials, input)

      for key <- [:session, :right, :purpose] do
        assert {:error, _} =
                 FP004Lab.history(c.subject, Map.put(c.credentials, key, Ecto.UUID.generate()))
      end

      assert :ok = FP004Lab.invalidate_review(c.subject, c.owner)
      assert {:error, _} = FP004Lab.history(c.subject, c.credentials)
      assert :ok = FP004Lab.review(c.subject, c.owner)
      assert {:ok, _} = FP004Lab.history(c.subject, c.credentials)
      assert :ok = FP004Lab.suppress(c.subject, c.owner)
      assert {:error, _} = FP004Lab.write(c.subject, c.credentials, input)
      assert {:error, _} = FP004Lab.history(c.subject, c.credentials)
      assert {:error, _} = FP004Lab.review(c.subject, c.owner)
    end
  end
end
