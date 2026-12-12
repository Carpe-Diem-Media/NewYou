if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.ExportTest do
    use ExUnit.Case, async: false
    alias Ecto.Adapters.SQL.Sandbox
    alias NewYou.{FP004Lab, Repo}
    import NewYou.FP004Lab.Fixture, only: [generation_status: 1, issued!: 1, release_status: 1]

    setup_all do
      FP004Lab.Fixture.migrate()
      Sandbox.mode(Repo, :auto)
      on_exit(fn -> Sandbox.mode(Repo, :manual) end)
      :ok
    end

    setup do
      FP004Lab.Fixture.subject()
    end

    test "release returns only eligible provenance once", c do
      {:ok, first} = FP004Lab.write(c.subject, c.credentials, c.input)

      {:ok, second} =
        FP004Lab.write(
          c.subject,
          c.credentials,
          Map.merge(c.input, %{
            operation_id: Ecto.UUID.generate(),
            kind: :correction,
            parent_id: first.id,
            value: "synthetic-b"
          })
        )

      {:ok, request} =
        FP004Lab.export_request(
          c.subject,
          c.owner,
          c.credentials,
          DateTime.add(DateTime.utc_now(), 60)
        )

      token = issued!(FP004Lab.export_generate(c.subject, c.owner, c.credentials, request))

      records =
        FP004Lab.Fixture.projection!(
          FP004Lab.export_release(c.subject, c.owner, c.credentials, request, token),
          2
        )

      assert Enum.map(records, & &1.id) == [first.id, second.id]
      assert Enum.map(records, & &1.value) == ["synthetic-a", "synthetic-b"]

      assert {:error, :denied} = release(c, request, token)
    end

    defp release(c, id, token),
      do: release_status(FP004Lab.export_release(c.subject, c.owner, c.credentials, id, token))

    defp request(c, seconds \\ 60) do
      FP004Lab.export_request(
        c.subject,
        c.owner,
        c.credentials,
        DateTime.add(DateTime.utc_now(), seconds)
      )
    end

    test "a withdrawal invalidates a prepared release and remains value-free in history", c do
      {:ok, first} = FP004Lab.write(c.subject, c.credentials, c.input)
      {:ok, id} = request(c)
      token = issued!(FP004Lab.export_generate(c.subject, c.owner, c.credentials, id))

      {:ok, withdrawal} =
        FP004Lab.write(
          c.subject,
          c.credentials,
          Map.merge(c.input, %{
            operation_id: Ecto.UUID.generate(),
            kind: :retraction,
            parent_id: first.id,
            value: nil
          })
        )

      assert {:error, :denied} = release(c, id, token)
      {:ok, fresh} = request(c)
      next = issued!(FP004Lab.export_generate(c.subject, c.owner, c.credentials, fresh))

      [original, removed] =
        FP004Lab.Fixture.projection!(
          FP004Lab.export_release(c.subject, c.owner, c.credentials, fresh, next),
          2
        )

      assert original.id == first.id
      assert removed.id == withdrawal.id
      assert removed.parent_id == original.id
      assert removed.kind == :retraction and is_nil(removed.value)
    end

    test "another valid subject cannot generate or redeem the original request", c do
      other = FP004Lab.Fixture.subject()
      assert {:ok, _} = FP004Lab.write(c.subject, c.credentials, c.input)
      assert {:ok, id} = request(c)

      assert {:error, :denied} =
               generation_status(
                 FP004Lab.export_generate(other.subject, other.owner, other.credentials, id)
               )

      token = issued!(FP004Lab.export_generate(c.subject, c.owner, c.credentials, id))

      assert {:error, :denied} = release(other, id, token)

      assert {:ok, 1} = release(c, id, token)
    end

    test "empty projection and wrong recipient or capability", c do
      assert {:ok, id} = request(c)
      token = issued!(FP004Lab.export_generate(c.subject, c.owner, c.credentials, id))

      assert {:error, :denied} = release(%{c | owner: Ecto.UUID.generate()}, id, token)

      assert {:error, :denied} = release(c, id, "bad")

      assert {:ok, 0} = release(c, id, token)
    end

    test "review and changed eligible projection invalidate the prepared release", c do
      {:ok, _} = FP004Lab.write(c.subject, c.credentials, c.input)
      {:ok, id} = request(c)
      token = issued!(FP004Lab.export_generate(c.subject, c.owner, c.credentials, id))

      {:ok, _} =
        FP004Lab.write(c.subject, c.credentials, %{c.input | operation_id: Ecto.UUID.generate()})

      assert {:error, :denied} = release(c, id, token)

      {:ok, id2} = request(c)
      assert :ok = FP004Lab.invalidate_review(c.subject, c.owner)
      assert :ok = FP004Lab.review(c.subject, c.owner)

      assert {:error, :denied} =
               generation_status(FP004Lab.export_generate(c.subject, c.owner, c.credentials, id2))
    end

    test "deletion request revokes a prepared capability even after cancellation", c do
      {:ok, id} = request(c)
      token = issued!(FP004Lab.export_generate(c.subject, c.owner, c.credentials, id))
      deletion = Ecto.UUID.generate()
      {:ok, _} = FP004Lab.request_deletion(c.subject, c.owner, deletion, true)
      assert {:error, :denied} = request(c)

      assert {:error, :denied} = release(c, id, token)

      assert :ok = FP004Lab.cancel_deletion(c.subject, c.owner, deletion, true)

      assert {:error, :denied} = release(c, id, token)

      assert Ash.get!(NewYou.FP004Lab.ExportRequest, id, authorize?: false).state == :revoked
    end

    test "expired and replaced credentials cannot release", c do
      assert {:error, :denied} = request(c, -1)
      {:ok, id} = request(c)
      token = issued!(FP004Lab.export_generate(c.subject, c.owner, c.credentials, id))
      {:ok, _} = FP004Lab.rotate(c.subject, c.owner, :session)

      assert {:error, :denied} = release(c, id, token)
    end

    test "scope excludes restricted, disposed, intake and other generic tokens", c do
      {:ok, kept} = FP004Lab.write(c.subject, c.credentials, c.input)

      {:ok, restricted} =
        FP004Lab.write(c.subject, c.credentials, %{c.input | operation_id: Ecto.UUID.generate()})

      {:ok, disposed} =
        FP004Lab.write(c.subject, c.credentials, %{c.input | operation_id: Ecto.UUID.generate()})

      {:ok, _} =
        FP004Lab.write(c.subject, c.credentials, %{
          c.input
          | operation_id: Ecto.UUID.generate(),
            value: "synthetic"
        })

      {:ok, _} =
        FP004Lab.save_intake(
          c.subject,
          c.credentials,
          Map.merge(c.input, %{
            operation_id: Ecto.UUID.generate(),
            field: :height,
            value: "unknown"
          })
        )

      {:ok, 1} =
        FP004Lab.set_policy(
          c.subject,
          c.owner,
          restricted.id,
          :restricted,
          :fixture_basis,
          Ecto.UUID.generate(),
          0
        )

      :ok = FP004Lab.dispose(c.subject, c.owner, restricted.id, 1)

      {:ok, 1} =
        FP004Lab.set_policy(c.subject, c.owner, disposed.id, :remove, :fixture_basis, nil, 0)

      :ok = FP004Lab.dispose(c.subject, c.owner, disposed.id, 1)
      {:ok, id} = request(c)
      token = issued!(FP004Lab.export_generate(c.subject, c.owner, c.credentials, id))

      [record] =
        FP004Lab.Fixture.projection!(
          FP004Lab.export_release(c.subject, c.owner, c.credentials, id, token),
          1
        )

      assert record.id == kept.id
      assert record.recorded_at == kept.recorded_at

      assert Map.keys(record) |> Enum.sort() ==
               Enum.sort([
                 :id,
                 :kind,
                 :value,
                 :parent_id,
                 :effective_at,
                 :version,
                 :operation_at,
                 :recorded_at
               ])
    end

    test "expiry is rechecked at generation and release", c do
      {:ok, id} = request(c)
      expire(id)

      assert {:error, :denied} =
               generation_status(FP004Lab.export_generate(c.subject, c.owner, c.credentials, id))

      {:ok, id2} = request(c)
      token = issued!(FP004Lab.export_generate(c.subject, c.owner, c.credentials, id2))
      expire(id2)

      assert {:error, :denied} = release(c, id2, token)
    end

    defp expire(id) do
      NewYou.FP004Lab.ExportRequest
      |> Ash.get!(id, authorize?: false)
      |> Ash.update!(%{expires_at: DateTime.add(DateTime.utc_now(), -1)},
        action: :age_fixture,
        authorize?: false
      )
    end

    test "release refuses an enclosing transaction before returning data", c do
      {:ok, id} = request(c)
      token = issued!(FP004Lab.export_generate(c.subject, c.owner, c.credentials, id))

      assert {:ok, {:error, :denied}} =
               Repo.transaction(fn ->
                 release(c, id, token)
               end)

      assert {:ok, 0} = release(c, id, token)

      record = Ash.get!(NewYou.FP004Lab.ExportRequest, id, authorize?: false)

      assert record.state == :released and is_nil(record.capability_digest) and
               is_nil(record.projection_digest)

      assert record.released_at
    end
  end
end
