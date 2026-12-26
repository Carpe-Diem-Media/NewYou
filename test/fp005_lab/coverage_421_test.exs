defmodule FP005Lab.Coverage421Test do
  use ExUnit.Case, async: true

  alias FP005Lab.Library

  defp delivery do
    %{
      subject: "alice",
      right: "right",
      plan: "digest",
      pin: %{shared: "s", en: "e", af: "a"},
      result: [%{slot: 1, option: "meal"}]
    }
  end

  defp snapshot do
    %{
      shared: "s",
      current: true,
      locales: %{
        en: %{id: "e", locale: :en, shared: "s", approved: true, current: true},
        af: %{id: "a", locale: :af, shared: "s", approved: true, current: true}
      }
    }
  end

  test "a false purpose denies reads and progress without invoking the owner" do
    {:ok, initial} = Library.new(delivery())
    authority = %{right: "right", access: true, purpose: true}
    entry = %{id: "entry", period: :daily, value: "helpful", health_fact: "fact-ref"}
    receipt = "8ec55995-6e65-4f5b-8133-288117478682"
    operation = {:progress, "alice", "right", "digest", "entry"}
    accept = fn {^operation, :daily, "helpful", "fact-ref"} -> {:ok, receipt} end
    {:ok, state} = Library.record(initial, "alice", authority, entry, accept)
    denied = %{authority | purpose: false}
    caller = self()

    owner = fn referral ->
      send(caller, {:owner_called, referral})
      {:ok, receipt}
    end

    assert {:error, :denied} = Library.read(state, "alice", denied, [snapshot()], :en, :kj)
    assert {:error, :denied} = Library.progress(state, "alice", denied)

    assert {:error, :denied} =
             Library.record(state, "alice", denied, %{entry | id: "another"}, owner)

    refute_received {:owner_called, _}
    visible = %{id: "entry", period: :daily, value: "helpful", health_receipt: receipt}
    assert {:ok, [^visible]} = Library.progress(state, "alice", authority)
    assert state.delivery == delivery()
  end

  test "missing or unapproved AF blocks both locale reads without changing delivery" do
    {:ok, state} = Library.new(delivery())
    authority = %{right: "right", access: true, purpose: true}
    current = snapshot()
    missing_af = put_in(current, [:locales], Map.delete(current.locales, :af))
    unapproved_af = put_in(current, [:locales, :af, :approved], false)

    for snapshot <- [missing_af, unapproved_af], locale <- [:en, :af] do
      assert {:error, :ineligible} =
               Library.read(state, "alice", authority, [snapshot], locale, :kj)
    end

    assert {:ok, %{delivery: retained}} =
             Library.read(state, "alice", authority, [current], :af, :kj)

    assert retained == delivery()
    assert state.delivery == delivery()
  end
end
