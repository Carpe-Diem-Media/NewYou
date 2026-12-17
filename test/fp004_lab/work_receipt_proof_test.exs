if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule NewYou.FP004Lab.WorkReceiptProofTest do
    use ExUnit.Case, async: true

    alias NewYou.FP004Lab.{Protocol.Impact, WorkReceiptProof}

    test "only an exact synthetic source receipt is observable; unavailable never means done" do
      decision = Ecto.UUID.generate()
      id = Ecto.UUID.generate()
      pin = {decision, id}
      built = %Impact{id: id, decision_id: decision}
      row = Ecto.put_meta(built, state: :loaded)
      assert WorkReceiptProof.observe(pin, {:ok, row}) == {:ok, :fixture_receipt_present}

      for unconfirmed <- [
            {:ok, nil},
            {:ok, built},
            {:ok, %{row | decision_id: Ecto.UUID.generate()}},
            {:ok, %{row | id: Ecto.UUID.generate()}},
            {:ok, %{id: id, decision_id: decision}},
            {:error, :fixture_source_offline}
          ] do
        assert WorkReceiptProof.observe(pin, unconfirmed) == {:error, :unavailable}
      end

      assert WorkReceiptProof.observe({nil, nil}, {:ok, %Impact{}}) == {:error, :unavailable}
    end
  end
end
