if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.AckBindingTest do
    use ExUnit.Case, async: true

    defp fixture(operation, args), do: apply(NewYou.FP004Lab.AckBinding, operation, args)

    test "an acknowledgement converges only for the exact shown fixture and does not release the hold" do
      binding = {:fixture_subject, :episode_one, :version_one}
      state = fixture(:new, [])
      assert state.hold
      assert {:error, :unavailable} = fixture(:acknowledge, [state, binding])
      {:ok, displayed} = fixture(:record_display, [state, binding])

      assert {:error, :unavailable} =
               fixture(:acknowledge, [displayed, put_elem(binding, 0, :other)])

      assert {:error, :unavailable} =
               fixture(:acknowledge, [displayed, put_elem(binding, 1, :other)])

      assert {:error, :unavailable} =
               fixture(:acknowledge, [displayed, put_elem(binding, 2, :other)])

      assert {:ok, recorded} = fixture(:acknowledge, [displayed, binding])
      assert {:ok, ^recorded} = fixture(:acknowledge, [recorded, binding])
      assert recorded.acknowledged == MapSet.new([binding])
      assert recorded.shown == MapSet.new([binding])
      assert recorded.hold
    end

    test "withdrawal and a newer fixture stay unresolved until the newer exact binding is shown" do
      first = {:fixture_subject, :episode_one, :version_one}
      next = {:fixture_subject, :episode_one, :version_two}
      {:ok, displayed} = fixture(:record_display, [fixture(:new, []), first])
      {:ok, recorded} = fixture(:acknowledge, [displayed, first])
      withdrawn = fixture(:withdraw, [recorded])
      assert withdrawn.hold
      assert {:error, :unavailable} = fixture(:record_display, [withdrawn, first])
      assert {:error, :unavailable} = fixture(:acknowledge, [withdrawn, first])
      {:ok, newer} = fixture(:advance, [withdrawn])
      assert newer.hold
      assert newer.acknowledged == MapSet.new([first])
      assert {:error, :unavailable} = fixture(:acknowledge, [newer, first])
      assert {:error, :unavailable} = fixture(:acknowledge, [newer, next])
      {:ok, shown} = fixture(:record_display, [newer, next])
      {:ok, second} = fixture(:acknowledge, [shown, next])
      assert second.acknowledged == MapSet.new([first, next])
      assert second.shown == MapSet.new([first, next])
      assert second.hold
    end
  end
end
