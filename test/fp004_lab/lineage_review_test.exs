if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.LineageReviewTest do
    use ExUnit.Case, async: false

    alias Ecto.Adapters.SQL.Sandbox
    alias NewYou.{FP004Lab, Repo}
    alias NewYou.FP004Lab.{Fixture, LineageReview}

    setup_all do
      Fixture.migrate()
    end

    setup do
      :ok = Sandbox.checkout(Repo)
      left = Fixture.subject()
      right = Fixture.subject()
      {:ok, left_event} = FP004Lab.write(left.subject, left.credentials, left.input)
      {:ok, right_event} = FP004Lab.write(right.subject, right.credentials, right.input)
      %{left: left, right: right, left_id: left_event.id, right_id: right_event.id}
    end

    test "a current fixture review is not an authorization and keeps two histories separate", c do
      assert {:ok, check} = prepare(c.left, c.right)
      assert {:ok, :requires_owner_review} = check.(c.left.credentials, c.right.credentials)
      assert {:error, :denied} = check.(c.right.credentials, c.left.credentials)
      assert {:error, :denied} = prepare(c.left, c.left)
      assert {:error, :denied} = FP004Lab.history(c.left.subject, c.right.credentials)
      assert {:error, :denied} = FP004Lab.history(c.right.subject, c.left.credentials)
      assert {:ok, [%{id: left_id}]} = FP004Lab.history(c.left.subject, c.left.credentials)
      assert {:ok, [%{id: right_id}]} = FP004Lab.history(c.right.subject, c.right.credentials)
      assert left_id == c.left_id
      assert right_id == c.right_id
    end

    test "a new assertion invalidates old review without rewriting either history", c do
      assert {:ok, check} = prepare(c.left, c.right)

      assert {:ok, event} =
               FP004Lab.write(c.left.subject, c.left.credentials, %{
                 c.left.input
                 | operation_id: Ecto.UUID.generate()
               })

      assert {:error, :denied} = check.(c.left.credentials, c.right.credentials)

      assert {:ok, [%{id: left_id}, %{id: new_id}]} =
               FP004Lab.history(c.left.subject, c.left.credentials)

      assert {:ok, [%{id: right_id}]} = FP004Lab.history(c.right.subject, c.right.credentials)
      assert {left_id, new_id, right_id} == {c.left_id, event.id, c.right_id}
      assert {:ok, current} = prepare(c.left, c.right)
      assert {:ok, :requires_owner_review} = current.(c.left.credentials, c.right.credentials)
    end

    test "disposing a later assertion cannot restore an earlier lineage review", c do
      assert {:ok, old} = prepare(c.left, c.right)
      right = c.right
      assert {:ok, before} = FP004Lab.history(right.subject, right.credentials)

      assert {:ok, event} =
               FP004Lab.write(right.subject, right.credentials, %{
                 right.input
                 | operation_id: Ecto.UUID.generate()
               })

      assert {:ok, 1} =
               FP004Lab.set_policy(
                 right.subject,
                 right.owner,
                 event.id,
                 :remove,
                 :fixture_basis,
                 nil,
                 0
               )

      assert :ok = FP004Lab.dispose(right.subject, right.owner, event.id, 1)
      assert {:ok, ^before} = FP004Lab.history(right.subject, right.credentials)
      assert {:error, :denied} = old.(c.left.credentials, right.credentials)
      assert {:ok, current} = prepare(c.left, right)
      assert {:ok, :requires_owner_review} = current.(c.left.credentials, right.credentials)
    end

    test "reversing the pair preserves both independent sources and either order becomes stale",
         c do
      assert {:ok, forward} = prepare(c.left, c.right)
      assert {:ok, reversed} = prepare(c.right, c.left)
      assert {:ok, :requires_owner_review} = reversed.(c.right.credentials, c.left.credentials)
      assert {:ok, :requires_owner_review} = forward.(c.left.credentials, c.right.credentials)

      updated = %{c.right.input | operation_id: Ecto.UUID.generate()}
      assert {:ok, _} = FP004Lab.write(c.right.subject, c.right.credentials, updated)
      assert {:error, :denied} = forward.(c.left.credentials, c.right.credentials)
      assert {:error, :denied} = reversed.(c.right.credentials, c.left.credentials)
      assert {:ok, [_]} = FP004Lab.history(c.left.subject, c.left.credentials)
    end

    test "fresh lookup refuses suppression and disposition fences without reusing the other owner",
         c do
      assert {:ok, check} = prepare(c.left, c.right)
      assert :ok = FP004Lab.suppress(c.right.subject, c.right.owner)
      assert {:error, :denied} = check.(c.left.credentials, c.right.credentials)
      assert {:error, :denied} = prepare(c.left, c.right)

      other = Fixture.subject()
      assert {:ok, _} = FP004Lab.write(other.subject, other.credentials, other.input)
      assert {:ok, other_check} = prepare(c.left, other)
      id = Ecto.UUID.generate()
      assert {:ok, _} = FP004Lab.request_deletion(other.subject, other.owner, id, true)
      assert {:error, :denied} = other_check.(c.left.credentials, other.credentials)
      assert {:error, :denied} = FP004Lab.history(other.subject, other.credentials)
      assert {:ok, [%{id: left_id}]} = FP004Lab.history(c.left.subject, c.left.credentials)
      assert left_id == c.left_id
    end

    defp prepare(left, right),
      do: LineageReview.prepare(left.subject, left.credentials, right.subject, right.credentials)
  end
end
