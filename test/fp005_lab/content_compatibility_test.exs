defmodule FP005Lab.ContentCompatibilityTest do
  use ExUnit.Case, async: true

  alias FP005Lab.ContentCompatibility, as: Witness

  defp fixture do
    %{
      shared: "shared-1",
      locales: %{
        en: %{id: "en-1", locale: :en, shared: "shared-1", approved: true, current: true},
        af: %{id: "af-1", locale: :af, shared: "shared-1", approved: true, current: true}
      },
      current: true
    }
  end

  test "pins both approved locales to the exact shared version" do
    assert {:ok, %{shared: "shared-1", en: "en-1", af: "af-1"} = pin} =
             Witness.pin(fixture())

    assert {:ok, ^pin} = Witness.reconstruct(pin, [fixture()])
    assert :eligible = Witness.current_use(pin, [fixture()])
    assert :ineligible = Witness.current_use(pin, [put_in(fixture().locales.af.approved, false)])
    assert :ineligible = Witness.current_use(pin, [put_in(fixture().locales.en.current, false)])
  end

  test "missing, mismatched, stale, unapproved or withdrawn locales fail closed" do
    valid = fixture()
    en = valid.locales.en
    af = valid.locales.af

    for invalid <- [
          put_in(valid.locales, %{en: en}),
          put_in(valid.locales.af, %{af | shared: "shared-2"}),
          put_in(valid.locales.af, %{af | locale: :en}),
          put_in(valid.locales.af, %{af | approved: false}),
          put_in(valid.locales.en, %{en | current: false}),
          put_in(valid.current, false),
          put_in(valid.locales.af, %{af | id: nil})
        ] do
      assert {:error, :ineligible} = Witness.pin(invalid)
    end
  end

  test "correction and withdrawal change current use, never the original identity" do
    original = fixture()
    {:ok, pin} = Witness.pin(original)

    successor = %{
      shared: "shared-2",
      locales: %{
        en: %{id: "en-2", locale: :en, shared: "shared-2", approved: true, current: true},
        af: %{id: "af-2", locale: :af, shared: "shared-2", approved: true, current: true}
      },
      current: true
    }

    retired = %{original | current: false}
    history = [retired, successor]

    assert {:ok, ^pin} = Witness.reconstruct(pin, history)
    assert {:ok, ^pin} = Witness.reconstruct(pin, history)
    assert :ineligible = Witness.current_use(pin, history)
    assert :ineligible = Witness.current_use(pin, [original, retired])
    assert {:ok, next} = Witness.pin(successor)
    assert next != pin
    assert :eligible = Witness.current_use(next, history)
    assert :ineligible = Witness.current_use(next, [retired, %{successor | current: false}])
    assert {:ok, ^next} = Witness.reconstruct(next, [retired, %{successor | current: false}])
  end

  test "exact reconstruction and current use reject substituted or absent references" do
    original = fixture()
    {:ok, pin} = Witness.pin(original)
    changed = put_in(original.locales.af.id, "af-other")

    assert {:error, :not_found} =
             Witness.reconstruct(pin, [put_in(original.locales.af.locale, :en)])

    assert {:error, :not_found} = Witness.reconstruct(pin, [changed])
    assert :ineligible = Witness.current_use(pin, [changed])
    assert {:error, :not_found} = Witness.reconstruct(pin, [])
    assert :ineligible = Witness.current_use(pin, [])
  end

  test "unavailable or incomplete snapshot collections cannot reconstruct a pin" do
    original = fixture()
    {:ok, pin} = Witness.pin(original)

    for snapshots <- [nil, :unavailable, %{}, [original | :unavailable]] do
      assert {:error, :not_found} = Witness.reconstruct(pin, snapshots)
    end
  end

  test "unavailable or incomplete snapshot collections cannot grant current eligibility" do
    original = fixture()
    {:ok, pin} = Witness.pin(original)

    for snapshots <- [nil, :unavailable, %{}, [original | :unavailable]] do
      assert :ineligible = Witness.current_use(pin, snapshots)
    end
  end
end
