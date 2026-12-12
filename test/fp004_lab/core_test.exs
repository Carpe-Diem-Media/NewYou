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
                     value: "synthetic-b"
                 }
                 |> Map.put(:parent_id, correction.id)
               )

      assert {:ok, history} = FP004Lab.history(c.subject, c.credentials)
      assert Enum.map(history, & &1.id) == [first.id, correction.id, retract.id]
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
