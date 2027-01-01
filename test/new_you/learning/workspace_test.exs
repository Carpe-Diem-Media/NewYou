defmodule NewYou.Learning.WorkspaceTest do
  use NewYou.DataCase, async: true

  alias NewYou.Learning
  alias NewYou.Learning.Workspace

  test "a signed session persists nested string keys and rejects stale saves" do
    id = Ash.UUID.generate()
    data = %{"people" => [%{"name" => "Synthetic learner"}]}
    assert {:ok, nil} = Learning.fetch(id)
    assert {:ok, original} = Learning.create(id, data)
    assert {:ok, %{data: ^data, version: 1}} = Learning.fetch(id)
    refute inspect(original) =~ "Synthetic learner"
    updated = Map.put(data, "notes", %{"lesson" => "done"})
    assert {:ok, %{version: 2}} = Learning.save(id, original, updated)
    assert {:error, _} = Learning.save(id, original, %{})
    assert {:ok, %{data: ^updated, version: 2}} = Learning.fetch(id)
  end

  test "a different session cannot read, create or overwrite another workspace" do
    id = Ash.UUID.generate()
    other = Ash.UUID.generate()
    actor = %{workspace_id: other}
    assert {:error, _} = Ash.create(Workspace, %{id: id, data: %{}}, actor: actor)
    assert {:ok, workspace} = Learning.create(id, %{})
    assert {:ok, nil} = Ash.get(Workspace, id, actor: actor, not_found_error?: false)
    assert {:error, _} = Learning.save(other, workspace, %{"notes" => %{}})
    assert {:ok, %{version: 1, data: %{}}} = Learning.fetch(id)
  end
end
