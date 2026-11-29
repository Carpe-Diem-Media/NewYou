defmodule NewYou.Commerce.PaystackVerifyGateTest do
  use NewYou.DataCase, async: false

  alias NewYou.Commerce.PaystackVerifyGate

  test "only the owning lease can publish a shared cooldown" do
    assert {:ok, gate} = PaystackVerifyGate.acquire()
    assert :paused = PaystackVerifyGate.acquire()
    assert PaystackVerifyGate.ready?(gate)
    assert {:ok, false} = Repo.transaction(fn -> PaystackVerifyGate.ready?(gate) end)

    forged = %{gate | token: Ash.UUID.generate()}
    refute PaystackVerifyGate.ready?(forged)
    assert {:error, :unavailable} = PaystackVerifyGate.complete(forged, 0)
    assert :paused = PaystackVerifyGate.acquire()

    assert :ok = PaystackVerifyGate.complete(gate, 3_600)
    assert :paused = PaystackVerifyGate.acquire()
    assert {:error, :unavailable} = PaystackVerifyGate.complete(gate, 0)

    row = Ash.get!(PaystackVerifyGate, :voelgoedwinkel_test_verify, authorize?: false)
    assert is_nil(row.token)
    assert DateTime.diff(row.unavailable_until, gate.unavailable_until) == 3_570
  end
end
