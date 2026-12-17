Code.require_file("submission_witness.exs", __DIR__)

defmodule NewYou.Lab.Fp003Vs04T02.FreezeTest do
  use ExUnit.Case, async: true

  alias NewYou.Lab.Fp003Vs04T02.SubmissionWitness, as: Witness

  @pin %{version: "fictional-pack-v1", locale: :af}
  @answers %{tile: :square, connector: :curve}
  @changed %{tile: :circle, connector: :curve}
  @request %{operation: :example_submit, revision: 0, pin: @pin, answers: @answers}
  @output %{result: :example_result, report: %{heading: :sample_title, body: :sample_body}}

  test "complete exact submission freezes one bundle and rejects later edits" do
    draft = Witness.new(@pin, @answers)
    assert {:ok, accepted} = Witness.submit(draft, @request)
    assert accepted.frozen == @request
    assert Witness.status(accepted) == :pending
    assert {:error, :not_editable} = Witness.edit(accepted, 0, @changed)
    assert accepted.frozen.answers == @answers
  end

  test "an incomplete input or wrong version/locale establishes no obligation" do
    draft = Witness.new(@pin, %{tile: :square})

    assert {:error, :cannot_freeze} =
             Witness.submit(draft, %{@request | answers: %{tile: :square}})

    complete = Witness.new(@pin, @answers)

    assert {:error, :cannot_freeze} =
             Witness.submit(complete, %{@request | pin: %{@pin | locale: :en}})

    assert {:error, :cannot_freeze} =
             Witness.submit(complete, %{@request | pin: %{@pin | version: "other"}})

    assert complete.frozen == nil
    assert Witness.status(complete) == :draft
  end

  test "an equal malformed pin cannot establish an obligation" do
    malformed_pins = [
      nil,
      %{version: "fictional-pack-v1"},
      %{@pin | locale: "af"},
      %{@pin | locale: :unsupported},
      %{@pin | version: "unlisted-fictional-pack"},
      Map.put(@pin, :extra, :example)
    ]

    for pin <- malformed_pins do
      draft = Witness.new(pin, @answers)
      request = %{@request | pin: pin}

      assert {:error, :cannot_freeze} = Witness.submit(draft, request),
             "invalid equal pin: #{inspect(pin)}"

      assert Witness.status(draft) == :draft
    end
  end

  test "the other allowed fixture locale can also be frozen" do
    pin = %{@pin | locale: :en}
    assert {:ok, accepted} = Witness.submit(Witness.new(pin, @answers), %{@request | pin: pin})
    assert accepted.frozen.pin == pin
  end

  test "edit-before-submit requires the current exact durable revision and answers" do
    assert {:ok, edited} = Witness.edit(Witness.new(@pin, @answers), 0, @changed)
    assert {:error, :cannot_freeze} = Witness.submit(edited, @request)

    assert {:error, :cannot_freeze} =
             Witness.submit(edited, %{@request | revision: 1})

    current = %{@request | revision: 1, answers: @changed}
    assert {:ok, accepted} = Witness.submit(edited, current)
    assert accepted.frozen == current
  end

  test "a sequenced refund intent first excludes a later submission" do
    original = Witness.new(@pin, @answers)
    assert {:ok, refund_first} = Witness.reserve_ordinary_refund(original)
    assert {:ok, ^refund_first} = Witness.reserve_ordinary_refund(refund_first)
    assert {:error, :refund_reserved} = Witness.submit(refund_first, @request)
    assert refund_first.frozen == nil
    assert Witness.status(refund_first) == :refund_reserved
  end

  test "a sequenced submission first excludes only the sample ordinary refund intent" do
    original = Witness.new(@pin, @answers)
    assert {:ok, accepted} = Witness.submit(original, @request)
    assert {:error, :already_accepted} = Witness.reserve_ordinary_refund(accepted)
    assert Witness.status(accepted) == :pending
  end

  test "an exact lost-acknowledgement retry is the same acceptance, mismatched replay is denied" do
    assert {:ok, first} = Witness.submit(Witness.new(@pin, @answers), @request)
    assert {:ok, ^first} = Witness.submit(first, @request)

    assert {:error, :submission_exists} =
             Witness.submit(first, %{@request | answers: @changed})

    assert {:error, :submission_exists} =
             Witness.submit(first, %{@request | operation: :different_operation})
  end

  test "failure and a partial artifact remain pending, later complete output is immutable" do
    assert {:ok, accepted} = Witness.submit(Witness.new(@pin, @answers), @request)

    assert {:pending, ^accepted} =
             Witness.prepare(accepted, fn _frozen -> {:error, :unavailable} end)

    assert {:pending, ^accepted} =
             Witness.prepare(accepted, fn _frozen -> {:ok, %{result: :partial}} end)

    assert {:ready, finished} =
             Witness.prepare(accepted, fn frozen ->
               assert frozen == @request
               {:ok, @output}
             end)

    assert Witness.status(finished) == :fixture_report_ready
    assert finished.frozen == accepted.frozen
    assert finished.output == @output

    assert {:ready, ^finished} =
             Witness.prepare(finished, fn _ -> flunk("must not run again") end)

    assert {:ok, ^finished} = Witness.submit(finished, @request)
  end

  test "preparing cannot generate any output before an accepted submission" do
    draft = Witness.new(@pin, @answers)

    assert {:error, :not_accepted} =
             Witness.prepare(draft, fn _ -> flunk("no pre-acceptance call") end)

    assert {:ok, refund_first} = Witness.reserve_ordinary_refund(draft)

    assert {:error, :not_accepted} =
             Witness.prepare(refund_first, fn _ -> flunk("no refund-first call") end)
  end
end
