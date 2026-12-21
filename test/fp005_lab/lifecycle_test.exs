defmodule FP005Lab.LifecycleTest do
  use ExUnit.Case, async: true
  alias FP005Lab.{Library, Lifecycle}

  test "activation, progress and correction retain serializable history" do
    delivery = %{
      subject: "person",
      right: "right",
      plan: "p1",
      pin: %{shared: "s", en: "e", af: "a"},
      result: [%{slot: 1}]
    }

    {:ok, state} = Lifecycle.new(delivery)
    {:ok, state} = Lifecycle.apply_action(state, :activate, %{plan: "p1", allowed: true})
    {:ok, state} = Lifecycle.apply_action(state, :pause, %{plan: "p1"})

    assert {:error, :denied} =
             Lifecycle.apply_action(state, :resume, %{plan: "p1", safety: false, allowed: true})

    {:ok, state} =
      Lifecycle.apply_action(state, :resume, %{plan: "p1", safety: true, allowed: true})

    entry = %{id: "1", period: :daily, value: "done"}

    {:ok, state} =
      Lifecycle.apply_action(state, :progress, %{
        actor: "person",
        authority: %{right: "right", access: true, purpose: true},
        entry: entry,
        referral: :accepted
      })

    successor = %{delivery | plan: "p2"}

    {:ok, state} =
      Lifecycle.apply_action(state, :correct, %{
        predecessor: "p1",
        successor: successor,
        allowed: true
      })

    assert Map.keys(Lifecycle.history(state)) |> Enum.sort() == ["p1", "p2"]
    assert :erlang.binary_to_term(:erlang.term_to_binary(state)) == state
  end

  test "replaying an earlier correction preserves the current library delivery and history" do
    original = %{
      subject: "fixture-participant",
      right: "fixture-right",
      plan: "p1",
      pin: %{shared: "s", en: "e", af: "a"},
      result: [%{slot: 1}]
    }

    first = %{original | plan: "p2", result: [%{slot: 2}]}
    second = %{original | plan: "p3", result: [%{slot: 3}]}
    first_correction = %{predecessor: original.plan, successor: first, allowed: true}
    second_correction = %{predecessor: first.plan, successor: second, allowed: true}

    assert {:ok, state} = Lifecycle.new(original)
    assert {:ok, corrected} = Lifecycle.apply_action(state, :correct, first_correction)
    assert corrected.library.delivery == first
    assert {:ok, ^corrected} = Lifecycle.apply_action(corrected, :correct, first_correction)
    assert {:ok, current} = Lifecycle.apply_action(corrected, :correct, second_correction)
    assert current.library.delivery == second

    assert {:ok, replayed} = Lifecycle.apply_action(current, :correct, first_correction)
    assert replayed.continuity.current == second.plan

    snapshot = %{
      shared: "s",
      current: true,
      locales: %{
        en: %{id: "e", locale: :en, shared: "s", approved: true, current: true},
        af: %{id: "a", locale: :af, shared: "s", approved: true, current: true}
      }
    }

    authority = %{right: original.right, access: true, purpose: true}

    assert {:ok, %{delivery: ^second}} =
             Library.read(replayed.library, original.subject, authority, [snapshot], :af, :kj)

    assert Lifecycle.history(replayed) == %{"p1" => original, "p2" => first, "p3" => second}
    assert replayed == current
  end
end
