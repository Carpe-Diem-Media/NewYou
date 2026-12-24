defmodule FP005Lab.LifecycleTest do
  use ExUnit.Case, async: true
  alias FP005Lab.Lifecycle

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
end
