defmodule FP005Lab.PublicationTest do
  use ExUnit.Case, async: true
  alias FP005Lab.Publication

  test "both locale approvals are required and revocation affects current publication" do
    editor = %{id: "editor", role: :editor, scope: "item"}
    reviewer = %{id: "reviewer", role: :reviewer, scope: "item"}
    publisher = %{id: "publisher", role: :publisher, scope: "item"}
    {:ok, state} = Publication.save(Publication.new("item"), 0, editor)
    {:ok, state} = Publication.cut(state, 1, "shared", "en", "af", editor)
    {:ok, state} = Publication.approve(state, "shared", :en, reviewer)
    command = %{target: "shared", predecessor: nil, due: 1, now: 1, actor: publisher}
    assert {:error, :ineligible} = Publication.publish(state, command)
    {:ok, state} = Publication.approve(state, "shared", :af, reviewer)
    {:ok, state} = Publication.publish(state, command)
    assert state.current.shared == "shared"
    {:ok, state} = Publication.revoke(state, "shared", :af, reviewer)
    refute state.current.locales.af.approved
  end
end
