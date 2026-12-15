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
    assert DateTime.diff(row.unavailable_until, gate.unavailable_until) == 3_510
  end

  test "lease expiry allows recovery without letting the expired owner clear a new fence" do
    assert {:ok, expired} = PaystackVerifyGate.acquire()

    assert %{num_rows: 1} =
             Repo.query!(
               "UPDATE commerce_paystack_verify_gates SET unavailable_until = CURRENT_TIMESTAMP WHERE token = $1",
               [Ecto.UUID.dump!(expired.token)]
             )

    refute PaystackVerifyGate.ready?(expired)
    assert {:error, :unavailable} = PaystackVerifyGate.complete(expired, 0)
    assert {:ok, successor} = PaystackVerifyGate.acquire()
    assert successor.token != expired.token
    assert {:error, :unavailable} = PaystackVerifyGate.complete(expired, 0)
    assert :ok = PaystackVerifyGate.complete(successor, 3_600)

    assert {:error, :unavailable} = PaystackVerifyGate.complete(expired, 0)
    assert :paused = PaystackVerifyGate.acquire()
  end
end
