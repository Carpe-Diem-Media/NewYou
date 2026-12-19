defmodule FP005Lab.Coverage411Test do
  use ExUnit.Case, async: true
  alias FP005Lab.Editorial

  @editor %{id: "editor", role: :editor, scope: "item"}
  @reviewer %{id: "reviewer", role: :reviewer, scope: "item"}
  @publisher %{id: "publisher", role: :publisher, scope: "item"}

  test "withdrawing the predecessor makes a scheduled activation stale" do
    state = Editorial.example_state()
    assert {:ok, state} = Editorial.save(state, %{revision: 1}, @editor)
    assert {:ok, state} = Editorial.cut(state, 2, "shared-2", "en-2", "af-2", @editor)
    assert {:ok, state} = Editorial.approve(state, "shared-2", :en, @reviewer)
    assert {:ok, state} = Editorial.approve(state, "shared-2", :af, @reviewer)
    assert {:ok, state} = Editorial.schedule(state, "shared-2", "shared-1", 20, @publisher)
    assert {:ok, state} = Editorial.withdraw(state, "shared-1", "withdraw-1", @publisher)
    assert state.current == nil
    assert {:error, :stale} = Editorial.execute(state, 20)
    assert state.current == nil
  end
end
