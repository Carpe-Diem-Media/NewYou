defmodule FP005Lab.Coverage410Test do
  use ExUnit.Case, async: true
  alias FP005Lab.Editorial

  @editor %{id: "editor", role: :editor, scope: "item"}
  @reviewer %{id: "reviewer", role: :reviewer, scope: "item"}
  @publisher %{id: "publisher", role: :publisher, scope: "item"}

  test "each cut needs its own paired approvals before activation" do
    state = Editorial.example_state()
    current = state.current
    assert {:ok, state} = Editorial.save(state, %{revision: 1}, @editor)
    assert {:ok, state} = Editorial.cut(state, 2, "shared-2", "en-2", "af-2", @editor)
    assert {:ok, state} = Editorial.approve(state, "shared-2", :en, @reviewer)

    assert {:error, :ineligible} =
             Editorial.schedule(state, "shared-2", "shared-1", 20, @publisher)

    assert state.current == current
    assert {:ok, state} = Editorial.approve(state, "shared-2", :af, @reviewer)
    assert {:ok, state} = Editorial.schedule(state, "shared-2", "shared-1", 20, @publisher)
    assert {:ok, state} = Editorial.execute(state, 20)
    assert state.current == state.cuts["shared-2"]
    assert state.current.shared == "shared-2"
    assert state.current.locales.en.id == "en-2"
    assert state.current.locales.af.id == "af-2"
  end
end
