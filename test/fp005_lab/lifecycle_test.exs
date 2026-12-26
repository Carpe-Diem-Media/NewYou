defmodule FP005Lab.LifecycleTest do
  use ExUnit.Case, async: true
  alias FP005Lab.{Library, Lifecycle}

  test "settlement forwards independent owner evidence without inferring a commitment" do
    plan = {:original_purchase_a, :plan_line_a, :zar, 7_000}
    qualification = {:fp005_terminal_fixture, :case_a, plan}
    commitment = {:commerce_commit_fixture, :obligation_a, plan}
    receipt = {:commerce_settled_fixture, :obligation_a, plan}

    assert Lifecycle.settlement(qualification, nil, [receipt]) == :no_established_obligation
    assert Lifecycle.settlement(qualification, commitment, [receipt]) == {:settled, plan}
  end

  test "settlement forwards independent owner evidence without inferring a commitment" do
    plan = {:original_purchase_a, :plan_line_a, :zar, 7_000}
    qualification = {:fp005_terminal_fixture, :case_a, plan}
    commitment = {:commerce_commit_fixture, :obligation_a, plan}
    receipt = {:commerce_settled_fixture, :obligation_a, plan}

    assert Lifecycle.settlement(qualification, nil, [receipt]) == :no_established_obligation
    assert Lifecycle.settlement(qualification, commitment, [receipt]) == {:settled, plan}
  end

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

    authority = %{right: "right", access: true, purpose: true}
    progress = %{actor: "person", authority: authority, entry: entry, referral: :accepted}
    mixed = %{progress | entry: Map.put(entry, :health_fact, "synthetic-health")}

    assert {:error, :referral_failed} = Lifecycle.apply_action(state, :progress, mixed)
    assert {:ok, []} = Library.progress(state.library, "person", authority)
    assert {:ok, state} = Lifecycle.apply_action(state, :progress, progress)
    assert {:ok, [^entry]} = Library.progress(state.library, "person", authority)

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

  test "replaying a consumed credit preserves the later correction and progress evidence" do
    original = %{
      subject: "fixture-participant",
      right: "fixture-right",
      plan: "p1",
      pin: %{shared: "s", en: "e", af: "a"},
      result: [%{slot: 1}]
    }

    first = %{original | plan: "p2", result: [%{slot: 2}]}
    second = %{original | plan: "p3", result: [%{slot: 3}]}

    qualification = %{
      included_credit: true,
      digital: true,
      materially_different: true,
      selected: true,
      original_at: 0,
      completed_at: 1,
      requested_at: 2
    }

    credit = %{id: "credit", successor: first, allowed: true}
    assert {:ok, state} = Lifecycle.new(original)

    reservation = %{id: credit.id, qualification: qualification}
    assert {:ok, reserved} = Lifecycle.apply_action(state, :reserve_credit, reservation)

    assert {:ok, regenerated} = Lifecycle.apply_action(reserved, :deliver_credit, credit)
    assert regenerated.library.delivery == first
    assert regenerated.continuity.current == first.plan

    assert {:ok, corrected} =
             Lifecycle.apply_action(regenerated, :correct, %{
               predecessor: first.plan,
               successor: second,
               allowed: true
             })

    assert {:ok, current} =
             Lifecycle.apply_action(corrected, :progress, %{
               actor: original.subject,
               authority: %{right: original.right, access: true, purpose: true},
               entry: %{id: "1", period: :daily, value: "done"},
               referral: :accepted
             })

    assert current.library.delivery == second
    assert current.library.evidence == [{:progress_recorded, "1"}]
    assert current.continuity.current == second.plan
    assert current.continuity.benefit == :consumed

    assert current.continuity.completed ==
             %{id: credit.id, predecessor: original.plan, successor: first}

    assert Lifecycle.history(current) == %{"p1" => original, "p2" => first, "p3" => second}
    assert {:ok, ^current} = Lifecycle.apply_action(current, :deliver_credit, credit)
  end
end
