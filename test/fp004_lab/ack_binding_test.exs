if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.AckBindingTest do
    use ExUnit.Case, async: true

    @english {:fixture_region_a, :en}
    @afrikaans {:fixture_region_a, :af}
    @other_region {:fixture_region_b, :en}

    defp fixture(operation, args), do: apply(NewYou.FP004Lab.AckBinding, operation, args)

    test "an acknowledgement converges only for the exact shown fixture and does not release the hold" do
      binding = {:fixture_subject, :episode_one, :version_one, @english, 1}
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

    test "the same episode and version cannot acknowledge another country or locale's display" do
      source = fixture(:new, [])
      first = {:fixture_subject, :episode_one, :version_one, @english, 1}
      {:ok, shown} = fixture(:record_display, [source, first])

      for variant <- [@afrikaans, @other_region] do
        mismatched = put_elem(first, 3, variant)
        assert {:error, :unavailable} = fixture(:acknowledge, [shown, mismatched])
        assert {:error, :unavailable} = fixture(:record_display, [source, mismatched])

        {:ok, local} = fixture(:for_variant, [variant])
        other = local.current
        assert {:error, :unavailable} = fixture(:acknowledge, [local, other])
        {:ok, local_shown} = fixture(:record_display, [local, other])
        {:ok, local_ack} = fixture(:acknowledge, [local_shown, other])
        assert local_ack.acknowledged == MapSet.new([other])
        assert local_ack.hold
      end

      assert {:error, :unavailable} = fixture(:for_variant, [{:fixture_region_b, :af}])
    end

    test "changing variant keeps the same episode and historical displays but not their authority" do
      initial = fixture(:new, [])
      en = initial.current
      {:ok, shown} = fixture(:record_display, [initial, en])
      {:ok, acknowledged} = fixture(:acknowledge, [shown, en])
      {:ok, next} = fixture(:advance, [acknowledged])
      {:ok, afrikaans} = fixture(:change_variant, [next, @afrikaans])

      af = {:fixture_subject, :episode_one, :version_two, @afrikaans, 2}
      assert afrikaans.current == af
      assert afrikaans.shown == MapSet.new([en])
      assert afrikaans.acknowledged == MapSet.new([en])
      assert {:error, :unavailable} = fixture(:acknowledge, [afrikaans, af])
      assert {:error, :unavailable} = fixture(:acknowledge, [afrikaans, en])

      {:ok, shown_af} = fixture(:record_display, [afrikaans, af])
      {:ok, ack_af} = fixture(:acknowledge, [shown_af, af])
      {:ok, regional} = fixture(:change_variant, [ack_af, @other_region])
      assert regional.current == {:fixture_subject, :episode_one, :version_two, @other_region, 3}
      assert regional.shown == MapSet.new([en, af])
      assert regional.acknowledged == regional.shown
      assert regional.hold
      assert {:error, :unavailable} = fixture(:acknowledge, [regional, regional.current])

      assert {:error, :unavailable} =
               fixture(:change_variant, [regional, {:fixture_region_b, :af}])

      assert {:error, :unavailable} =
               fixture(:change_variant, [fixture(:withdraw, [regional]), @english])
    end

    test "returning to English needs its own display; ordinary retries keep the same receipt" do
      start = fixture(:new, [])
      en_first = start.current
      {:ok, shown_en} = fixture(:record_display, [start, en_first])
      {:ok, ack_en} = fixture(:acknowledge, [shown_en, en_first])
      {:ok, af} = fixture(:change_variant, [ack_en, @afrikaans])
      {:ok, shown_af} = fixture(:record_display, [af, af.current])
      {:ok, ack_af} = fixture(:acknowledge, [shown_af, af.current])

      {:ok, back} = fixture(:change_variant, [ack_af, @english])
      en_again = back.current
      assert {:error, :unavailable} = fixture(:acknowledge, [back, en_again])
      assert {:error, :unavailable} = fixture(:record_display, [back, en_first])
      assert en_first != en_again
      assert back.shown == MapSet.new([en_first, af.current])
      assert back.acknowledged == back.shown
      assert back.hold

      {:ok, shown_again} = fixture(:record_display, [back, en_again])
      assert {:ok, ^shown_again} = fixture(:record_display, [shown_again, en_again])
      assert {:error, :unavailable} = fixture(:acknowledge, [shown_again, en_first])
      assert shown_again.acknowledged == back.acknowledged
      {:ok, acknowledged} = fixture(:acknowledge, [shown_again, en_again])
      assert {:ok, ^acknowledged} = fixture(:acknowledge, [acknowledged, en_again])
      assert {:ok, ^acknowledged} = fixture(:change_variant, [acknowledged, @english])
      assert acknowledged.shown == MapSet.new([en_first, af.current, en_again])
      assert acknowledged.acknowledged == acknowledged.shown
      assert acknowledged.hold
    end

    test "withdrawal and a newer fixture stay unresolved until the newer exact binding is shown" do
      first = {:fixture_subject, :episode_one, :version_one, @english, 1}
      next = {:fixture_subject, :episode_one, :version_two, @english, 1}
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
