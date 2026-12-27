defmodule FP005Lab.EditorialTest do
  use ExUnit.Case, async: true
  alias FP005Lab.{ContentCompatibility, Editorial}

  @editor %{id: "editor", role: :editor, scope: "item"}
  @reviewer %{id: "reviewer", role: :reviewer, scope: "item"}
  @publisher %{id: "publisher", role: :publisher, scope: "item"}

  test "draft revision fencing, exact cuts and paired approvals" do
    state = Editorial.new("item")

    assert {:error, :forbidden} =
             Editorial.save(state, %{revision: 0}, %{@editor | scope: "other"})

    assert {:ok, state} = Editorial.save(state, %{revision: 0}, @editor)
    assert {:error, :stale} = Editorial.save(state, %{revision: 0}, @editor)
    assert {:ok, state} = Editorial.cut(state, 1, "shared-1", "en-1", "af-1", @editor)
    assert {:ok, state} = Editorial.approve(state, "shared-1", :en, @reviewer)
    assert {:error, :ineligible} = Editorial.schedule(state, "shared-1", nil, 10, @publisher)
    assert {:ok, state} = Editorial.approve(state, "shared-1", :af, @reviewer)
    assert {:ok, state} = Editorial.schedule(state, "shared-1", nil, 10, @publisher)
    assert {:error, :not_due} = Editorial.execute(state, 9)
    assert {:ok, state} = Editorial.execute(state, 10)

    assert {:ok, %{shared: "shared-1", en: "en-1", af: "af-1"}} =
             ContentCompatibility.pin(state.current)

    assert {:ok, ^state} = Editorial.execute(state, 10)
  end

  test "a new schedule cannot republish the current cut or duplicate its history" do
    state = Editorial.example_state()
    current = state.current.shared

    assert {:error, :stale} = Editorial.schedule(state, current, current, 10, @publisher)
    assert {:ok, ^state} = Editorial.execute(state, 10)

    {:ok, draft} = Editorial.save(state, %{revision: 1}, @editor)
    {:ok, cut} = Editorial.cut(draft, 2, "shared-2", "en-2", "af-2", @editor)
    {:ok, reviewed} = Editorial.approve(cut, "shared-2", :en, @reviewer)
    {:ok, approved} = Editorial.approve(reviewed, "shared-2", :af, @reviewer)
    {:ok, scheduled} = Editorial.schedule(approved, "shared-2", current, 20, @publisher)
    {:ok, published} = Editorial.execute(scheduled, 20)

    assert published.current.shared == "shared-2"
    assert [%{shared: ^current, current: false}] = published.history
    assert {:ok, ^published} = Editorial.execute(published, 20)

    assert {:error, :ineligible} =
             Editorial.schedule(published, current, "shared-2", 30, @publisher)

    assert {:ok, pin} = ContentCompatibility.pin(state.current)
    assert {:ok, ^pin} = ContentCompatibility.reconstruct(pin, published.history)
  end

  test "revoking a published locale blocks current use without erasing the pinned identity" do
    state = Editorial.example_state()
    {:ok, pin} = ContentCompatibility.pin(state.current)
    {:ok, revoked} = Editorial.revoke(state, pin.shared, :af, @reviewer)
    assert {:ok, ^pin} = ContentCompatibility.reconstruct(pin, [revoked.current])
    assert :ineligible = ContentCompatibility.current_use(pin, [revoked.current])
    {:ok, restored} = Editorial.approve(revoked, pin.shared, :af, @reviewer)
    assert :eligible = ContentCompatibility.current_use(pin, [restored.current])
  end

  test "stale approval blocks scheduled activation without replacing current" do
    state = Editorial.example_state()
    assert {:ok, state} = Editorial.save(state, %{revision: 1}, @editor)
    assert {:ok, state} = Editorial.cut(state, 2, "shared-2", "en-2", "af-2", @editor)
    assert {:ok, state} = Editorial.approve(state, "shared-2", :en, @reviewer)
    assert {:ok, state} = Editorial.approve(state, "shared-2", :af, @reviewer)
    assert {:ok, state} = Editorial.schedule(state, "shared-2", "shared-1", 20, @publisher)
    assert {:ok, state} = Editorial.revoke(state, "shared-2", :af, @reviewer)
    assert {:error, :ineligible} = Editorial.execute(state, 20)
    assert state.current.shared == "shared-1"
  end

  test "a withdrawn cut remains historical when a new publication replaces it" do
    state = Editorial.example_state()
    {:ok, original} = ContentCompatibility.pin(state.current)
    {:ok, withdrawn} = Editorial.withdraw(state, original.shared, "withdraw-first", @publisher)
    assert is_nil(withdrawn.current)
    assert {:ok, ^original} = ContentCompatibility.reconstruct(original, withdrawn.history)

    assert {:error, :ineligible} =
             Editorial.schedule(withdrawn, original.shared, nil, 10, @publisher)

    {:ok, draft} = Editorial.save(withdrawn, %{revision: 1}, @editor)
    {:ok, cut} = Editorial.cut(draft, 2, "shared-2", "en-2", "af-2", @editor)
    {:ok, approved_en} = Editorial.approve(cut, "shared-2", :en, @reviewer)
    {:ok, approved_pair} = Editorial.approve(approved_en, "shared-2", :af, @reviewer)
    {:ok, scheduled} = Editorial.schedule(approved_pair, "shared-2", nil, 20, @publisher)
    {:ok, published} = Editorial.execute(scheduled, 20)

    assert {:ok, %{shared: "shared-2", en: "en-2", af: "af-2"}} =
             ContentCompatibility.pin(published.current)

    assert published.history == withdrawn.history

    assert :ineligible =
             ContentCompatibility.current_use(original, [published.cuts[original.shared]])
  end

  test "an unrecorded withdrawal command without a target is stale while a cut is current" do
    published = Editorial.example_state()

    assert {:error, :stale} = Editorial.withdraw(published, nil, "unrecorded", @publisher)
    assert {:error, :forbidden} = Editorial.withdraw(published, nil, "unrecorded", @editor)
  end

  test "an unrecorded withdrawal command without a target is stale after withdrawal" do
    published = Editorial.example_state()
    {:ok, withdrawn} = Editorial.withdraw(published, "shared-1", "w1", @publisher)

    assert {:error, :stale} = Editorial.withdraw(withdrawn, nil, "unrecorded", @publisher)
    assert {:ok, ^withdrawn} = Editorial.withdraw(withdrawn, "shared-1", "w1", @publisher)
    assert {:error, :invalid} = Editorial.withdraw(withdrawn, "other", "w1", @publisher)
    assert {:error, :invalid} = Editorial.withdraw(withdrawn, nil, "w1", @publisher)
  end

  test "withdrawal targets an exact published edition and replay converges" do
    state = Editorial.example_state()
    assert {:error, :stale} = Editorial.withdraw(state, "wrong", "w1", @publisher)
    assert {:ok, withdrawn} = Editorial.withdraw(state, "shared-1", "w1", @publisher)
    assert withdrawn.current == nil
    assert {:ok, ^withdrawn} = Editorial.withdraw(withdrawn, "shared-1", "w1", @publisher)
    assert {:error, :stale} = Editorial.withdraw(withdrawn, "shared-1", "w2", @publisher)
    assert {:error, :forbidden} = Editorial.withdraw(state, "shared-1", "w1", @reviewer)
    assert {:ok, state} = Editorial.save(state, %{revision: 1}, @editor)
    assert {:ok, state} = Editorial.cut(state, 2, "shared-2", "en-2", "af-2", @editor)
    assert {:ok, state} = Editorial.approve(state, "shared-2", :en, @reviewer)
    assert {:ok, state} = Editorial.approve(state, "shared-2", :af, @reviewer)
    assert {:ok, state} = Editorial.schedule(state, "shared-2", "shared-1", 20, @publisher)
    assert {:ok, state} = Editorial.execute(state, 20)
    assert {:ok, retired} = Editorial.withdraw(state, "shared-1", "old-correction", @publisher)
    assert retired.current == state.current
    assert retired.withdrawals["old-correction"] == "shared-1"
    assert {:ok, ^retired} = Editorial.withdraw(retired, "shared-1", "old-correction", @publisher)
    assert {:error, :stale} = Editorial.withdraw(retired, "shared-1", "another", @publisher)

    assert {:error, :invalid} =
             Editorial.withdraw(retired, "shared-2", "old-correction", @publisher)

    assert state.current.shared == "shared-2"
    assert Enum.find(state.history, &(&1.shared == "shared-1")).current == false
  end
end
