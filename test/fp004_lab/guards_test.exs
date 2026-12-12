if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.GuardsTest do
    use ExUnit.Case, async: false

    alias Ecto.Adapters.SQL.Sandbox
    alias NewYou.{FP004Lab, Repo}
    alias NewYou.FP004Lab.Event

    setup_all do
      FP004Lab.Fixture.migrate()
    end

    setup do
      :ok = Sandbox.checkout(Repo)
      FP004Lab.Fixture.subject()
    end

    test "the owner rejects forged provenance, free text and missing replay fields", c do
      for altered <- [
            Map.put(c.input, :verified, true),
            Map.put(c.input, :reviewed_generation, 1),
            Map.put(c.input, :session_ref, "forged"),
            Map.put(c.input, :right_ref, "forged"),
            Map.put(c.input, :purpose_ref, "forged"),
            Map.put(c.input, :recorded_at, c.input.effective_at),
            Map.put(c.input, :source, :expert),
            Map.put(c.input, :known_at, c.input.effective_at),
            %{c.input | value: "outside-fixture-catalogue"}
          ] do
        assert {:error, _} = write(c, altered)
      end

      assert {:ok, []} = FP004Lab.history(c.subject, c.credentials)
      assert {:ok, event} = write(c, c.input)
      assert event.source == :synthetic_self_report
      assert {:error, _} = write(c, Map.delete(c.input, :value))
      assert {:error, _} = write(c, Map.delete(c.input, :effective_at))
      assert {:error, _} = write(c, %{c.input | kind: :verification})
      assert {:ok, [_]} = FP004Lab.history(c.subject, c.credentials)
    end

    test "an edit may only name the current unretracted tip of this subject's history", c do
      assert {:ok, first} = write(c, c.input)

      change =
        Map.merge(c.input, %{
          operation_id: Ecto.UUID.generate(),
          kind: :correction,
          parent_id: first.id,
          value: "synthetic-b"
        })

      assert {:ok, correction} = write(c, change)
      assert {:error, _} = write(c, %{change | operation_id: Ecto.UUID.generate()})

      assert {:ok, retraction} =
               write(c, %{
                 change
                 | kind: :retraction,
                   value: nil,
                   operation_id: Ecto.UUID.generate(),
                   parent_id: correction.id
               })

      assert {:error, _} =
               write(c, %{change | operation_id: Ecto.UUID.generate(), parent_id: retraction.id})

      assert {:ok, replay} = write(c, change)
      assert replay.id == correction.id
    end

    test "private read and create reject an ordinary direct caller", c do
      assert {:ok, first} = write(c, c.input)
      assert {:ok, []} = Ash.read(Event, actor: c.credentials)

      assert {:error, %Ash.Error.Forbidden{}} =
               Ash.create(
                 Event,
                 Map.merge(c.input, %{
                   subject_id: c.subject,
                   reviewed_generation: first.reviewed_generation,
                   session_ref: first.session_ref,
                   right_ref: first.right_ref,
                   purpose_ref: first.purpose_ref,
                   operation_id: Ecto.UUID.generate(),
                   version: 2,
                   operation_at: DateTime.utc_now()
                 }),
                 action: :record,
                 actor: c.credentials
               )

      assert {:ok, [_]} = FP004Lab.history(c.subject, c.credentials)
    end

    test "two independent identical observations have separate server provenance", c do
      assert {:ok, first} = write(c, c.input)
      assert {:ok, second} = write(c, %{c.input | operation_id: Ecto.UUID.generate()})
      assert first.id != second.id
      assert first.version == 1 and second.version == 2
      assert DateTime.compare(first.effective_at, c.input.effective_at) == :eq
      assert DateTime.compare(first.operation_at, first.recorded_at) != :gt
      assert {:ok, [_, _]} = FP004Lab.history(c.subject, c.credentials)
    end

    test "credentials from a different registered fixture cannot exercise owner or participant rights",
         c do
      other = FP004Lab.Fixture.subject()
      assert {:ok, approval} = FP004Lab.review_empty(c.subject, c.owner)
      assert {:error, _} = FP004Lab.apply_empty(c.subject, other.owner, approval)
      assert {:error, _} = FP004Lab.review_empty(c.subject, other.owner)
      assert {:error, _} = FP004Lab.invalidate_review(c.subject, other.owner)
      assert {:error, _} = FP004Lab.suppress(c.subject, other.owner)

      for key <- [:session, :right, :purpose] do
        credentials = Map.put(c.credentials, key, Map.fetch!(other.credentials, key))
        assert {:error, _} = FP004Lab.write(c.subject, credentials, c.input)
      end

      assert {:ok, []} = FP004Lab.history(c.subject, c.credentials)
    end

    test "registration alone cannot admit data before an independent owner check", c do
      id = Ecto.UUID.generate()

      credentials = %{
        session: Ecto.UUID.generate(),
        right: Ecto.UUID.generate(),
        purpose: Ecto.UUID.generate()
      }

      owner = Ecto.UUID.generate()

      assert :ok =
               FP004Lab.register(
                 id,
                 credentials.session,
                 credentials.right,
                 credentials.purpose,
                 owner
               )

      assert {:error, _} = FP004Lab.review(id, c.owner)
      assert {:error, _} = FP004Lab.write(id, credentials, c.input)
      assert {:error, _} = FP004Lab.history(id, credentials)
      assert :ok = FP004Lab.review(id, owner)
      assert {:ok, []} = FP004Lab.history(id, credentials)
    end

    test "a registered session cannot admit a second subject", c do
      id = Ecto.UUID.generate()
      %{session: session, right: right, purpose: purpose} = c.credentials
      assert {:error, _} = FP004Lab.register(id, session, right, purpose, Ecto.UUID.generate())
      assert {:error, _} = FP004Lab.history(id, c.credentials)
      assert {:error, _} = FP004Lab.write(id, c.credentials, c.input)
      assert {:ok, []} = FP004Lab.history(c.subject, c.credentials)
    end

    test "an owner rotation excludes each previously valid credential even on replay", c do
      assert {:ok, first} = write(c, c.input)

      Enum.reduce([:session, :right, :purpose], c.credentials, fn key, current ->
        assert {:error, _} = FP004Lab.rotate(c.subject, Ecto.UUID.generate(), key)
        assert {:ok, original} = FP004Lab.write(c.subject, current, c.input)
        assert original.id == first.id
        assert {:ok, replacement} = FP004Lab.rotate(c.subject, c.owner, key)
        assert {:error, _} = FP004Lab.history(c.subject, current)
        assert {:error, _} = FP004Lab.write(c.subject, current, c.input)

        assert {:error, _} =
                 FP004Lab.write(c.subject, current, %{
                   c.input
                   | operation_id: Ecto.UUID.generate()
                 })

        updated = Map.put(current, key, replacement)
        assert {:ok, [_]} = FP004Lab.history(c.subject, updated)
        updated
      end)
    end

    defp write(c, input), do: FP004Lab.write(c.subject, c.credentials, input)
  end
end
