defmodule FP005Lab.LibraryTest do
  use ExUnit.Case, async: true
  alias FP005Lab.Library

  defp delivery,
    do: %{
      subject: "alice",
      right: "right",
      plan: "digest",
      pin: %{shared: "s", en: "e", af: "a"},
      result: [%{slot: 1, option: "meal"}]
    }

  defp authority, do: %{right: "right", access: true, purpose: true}

  defp snapshot,
    do: %{
      shared: "s",
      current: true,
      locales: %{
        en: %{id: "e", locale: :en, shared: "s", approved: true, current: true},
        af: %{id: "a", locale: :af, shared: "s", approved: true, current: true}
      }
    }

  test "protected history and presentation retain the exact delivery" do
    {:ok, state} = Library.new(delivery())
    assert {:ok, en} = Library.read(state, "alice", authority(), [snapshot()], :en, :kj)
    assert {:ok, af} = Library.read(state, "alice", authority(), [snapshot()], :af, :kcal)
    assert en.delivery == af.delivery and en.delivery == delivery()
    assert {en.locale, en.unit, af.locale, af.unit} == {:en, :kj, :af, :kcal}
    assert {:error, :denied} = Library.read(state, "bob", authority(), [snapshot()], :en, :kj)

    assert {:error, :denied} =
             Library.read(state, "alice", %{authority() | access: false}, [snapshot()], :en, :kj)

    assert {:error, :ineligible} =
             Library.read(state, "alice", authority(), [%{snapshot() | current: false}], :af, :kj)
  end

  test "private progress deduplicates retries and routes a health fact to its owner" do
    {:ok, state} = Library.new(delivery())
    entry = %{id: "entry", period: :daily, value: "helpful", health_fact: "fact-ref"}
    owner = fn "fact-ref" -> :accepted end
    assert {:ok, state} = Library.record(state, "alice", authority(), entry, owner)
    assert {:ok, same} = Library.record(state, "alice", authority(), entry, owner)
    assert same == state

    assert {:error, :conflict} =
             Library.record(state, "alice", authority(), %{entry | value: "other"}, owner)

    visible = Map.delete(entry, :health_fact)
    assert {:ok, [^visible]} = Library.progress(state, "alice", authority())
    assert {:error, :denied} = Library.progress(state, "bob", authority())
    assert state.delivery == delivery()
    assert state.evidence == [{:progress_recorded, "entry"}, {:safety_referred, "entry"}]
  end

  test "failed owner referral is not reported as a complete save" do
    {:ok, state} = Library.new(delivery())
    entry = %{id: "entry", period: :weekly, value: "helpful", health_fact: "fact-ref"}

    assert {:error, :referral_failed} =
             Library.record(state, "alice", authority(), entry, fn _ -> :failed end)

    assert {:ok, []} = Library.progress(state, "alice", authority())
  end

  test "restriction and deletion deny restored authority without creating access" do
    {:ok, state} = Library.new(delivery())
    restricted = Library.restrict(state, :access)

    assert {:error, :denied} =
             Library.read(restricted, "alice", authority(), [snapshot()], :en, :kj)

    deleted = Library.restrict(state, :deleted)
    assert {:error, :denied} = Library.progress(deleted, "alice", authority())
    assert {:error, :denied} = Library.read(deleted, "alice", authority(), [snapshot()], :en, :kj)
  end
end
