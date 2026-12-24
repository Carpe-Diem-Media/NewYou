defmodule NewYou.FP004Lab.DeletionInventoryTest do
  use ExUnit.Case, async: true
  alias NewYou.FP004Lab.DeletionInventory

  setup do
    root = %{id: "root", kind: :observation, parent_id: nil, disposition: :active}
    child = %{id: "child", kind: :replacement, parent_id: "root", disposition: :active}
    other = %{root | id: "other"}
    copy = %{id: "copy"}
    policy = %{authority_id: "owner"}
    request = %{authority_id: "owner", event_ids: ["child", "other", "root"], copy_ids: ["copy"]}
    %{events: [root, child, other], root: root, copy: copy, request: request, policy: policy}
  end

  test "plans matching inventory in source order, omitting families still waiting for policy",
       c do
    policy_for = fn
      "root" -> {:ok, c.policy}
      "other" -> {:ok, nil}
    end

    assert {:ok, [{c.root, c.policy}]} ==
             DeletionInventory.plan(c.request, c.events, [c.copy], policy_for)
  end

  test "changed event or copy snapshots cannot produce a disposition plan", c do
    no_read = fn _ -> flunk("do not read policies until both inventories match") end

    assert :pending == DeletionInventory.plan(c.request, tl(c.events), [c.copy], no_read)
    assert :pending == DeletionInventory.plan(c.request, c.events, [], no_read)
    assert :pending == DeletionInventory.plan(c.request, c.events, [%{id: "later-copy"}], no_read)
  end

  test "a nonmatching stored policy yields no partial plan for the other family", c do
    policy_for = fn
      "root" -> {:ok, c.policy}
      "other" -> {:ok, %{authority_id: "other-owner"}}
    end

    assert :pending == DeletionInventory.plan(c.request, c.events, [c.copy], policy_for)
  end

  test "a stored-policy read error stays distinct from a missing policy", c do
    assert {:error, :inventory_failed} ==
             DeletionInventory.plan(c.request, c.events, [c.copy], fn _ ->
               {:error, :unavailable}
             end)
  end

  test "an already disposed root is not planned again", c do
    [root, child, other] = c.events

    assert {:ok, [{other, c.policy}]} ==
             DeletionInventory.plan(
               c.request,
               [%{root | disposition: :disposed}, child, other],
               [c.copy],
               fn
                 "other" -> {:ok, c.policy}
               end
             )
  end
end
