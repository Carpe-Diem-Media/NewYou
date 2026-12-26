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

  test "mixed progress keeps only an owner receipt and reconciles an exact retry" do
    {:ok, original} = Library.new(delivery())
    entry = %{id: "entry", period: :daily, value: "helpful", health_fact: "synthetic-a"}
    receipt = "8ec55995-6e65-4f5b-8133-288117478682"
    expected = %{id: "entry", period: :daily, value: "helpful", health_receipt: receipt}

    owner = fn
      {{:progress, "alice", "right", "digest", "entry"}, :daily, "helpful", "synthetic-a"} ->
        send(self(), :reconciled_with_owner)
        {:ok, receipt}
    end

    assert {:ok, state} = Library.record(original, "alice", authority(), entry, owner)
    assert_received :reconciled_with_owner
    assert {:ok, ^state} = Library.record(state, "alice", authority(), entry, owner)
    assert_received :reconciled_with_owner

    assert {:error, :conflict} =
             Library.record(state, "alice", authority(), %{entry | value: "other"}, owner)

    assert state.entries == %{"entry" => expected}
    assert {:ok, [^expected]} = Library.progress(state, "alice", authority())
    assert {:error, :denied} = Library.progress(state, "bob", authority())
    assert state.delivery == delivery()

    assert state.evidence == [
             {:progress_recorded, "entry"},
             {:health_observation_accepted, "entry"}
           ]
  end

  test "an ordinary progress-only entry and its replay need no Health referral" do
    {:ok, original} = Library.new(delivery())
    entry = %{id: "ordinary", period: :weekly, value: "helpful"}

    progress_owner = fn
      {{:progress, "alice", "right", "digest", "ordinary"}, :weekly, "helpful", nil} -> {:ok, nil}
      _ -> flunk("ordinary progress sent a Health fact")
    end

    assert {:ok, state} = Library.record(original, "alice", authority(), entry, progress_owner)
    assert {:ok, ^state} = Library.record(state, "alice", authority(), entry, progress_owner)
    assert {:ok, [^entry]} = Library.progress(state, "alice", authority())
    assert state.evidence == [{:progress_recorded, "ordinary"}]
  end

  test "failed owner referral is not reported as a complete save" do
    {:ok, state} = Library.new(delivery())
    entry = %{id: "entry", period: :weekly, value: "helpful", health_fact: "fact-ref"}

    assert {:error, :referral_failed} =
             Library.record(state, "alice", authority(), entry, fn _ -> :failed end)

    assert {:ok, []} = Library.progress(state, "alice", authority())
  end

  test "a changed Health fact reaches its owner and deletion clears the saved receipt" do
    {:ok, original} = Library.new(delivery())
    entry = %{id: "entry", period: :daily, value: "helpful", health_fact: "synthetic-a"}
    receipt = "8ec55995-6e65-4f5b-8133-288117478682"
    operation = {:progress, "alice", "right", "digest", "entry"}

    owner = fn {^operation, :daily, "helpful", fact} ->
      send(self(), {:owner_checked, fact})
      if fact == "synthetic-a", do: {:ok, receipt}, else: {:error, :conflict}
    end

    assert {:ok, state} = Library.record(original, "alice", authority(), entry, owner)
    assert_received {:owner_checked, "synthetic-a"}
    saved = %{id: "entry", period: :daily, value: "helpful", health_receipt: receipt}

    # The whole state is compared, so no Health value or digest can be retained.
    assert state == %{
             original
             | entries: %{"entry" => saved},
               evidence: [
                 {:progress_recorded, "entry"},
                 {:health_observation_accepted, "entry"}
               ]
           }

    changed = %{entry | health_fact: "synthetic-b"}
    assert {:error, :conflict} = Library.record(state, "alice", authority(), changed, owner)
    assert_received {:owner_checked, "synthetic-b"}

    deleted = Library.restrict(state, :deleted)
    assert deleted == %{original | restriction: :deleted}
    assert {:error, :denied} = Library.record(deleted, "alice", authority(), entry, owner)
    refute_received {:owner_checked, _}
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
