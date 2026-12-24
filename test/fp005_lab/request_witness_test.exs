defmodule NewYou.FP005Lab.RequestWitnessTest do
  use ExUnit.Case, async: true

  alias NewYou.FP005Lab.RequestWitness, as: W

  @binding {:request, :subject, :basis, :right, :receipt}
  @evidence {:success, @binding, :current_authority, :plan, :available, :owner_consequence}

  test "fulfilment requires both exact observations and exact replay converges" do
    request = W.new(@binding)
    {:ok, running} = W.start(request, :attempt_one)
    assert {:error, :unavailable} = W.complete(running, :attempt_one, put_elem(@evidence, 5, nil))
    assert {:ok, fulfilled} = W.complete(running, :attempt_one, @evidence)
    assert fulfilled.status == :fulfilled
    assert fulfilled.right == :consumed_witness
    assert {:ok, ^fulfilled} = W.complete(fulfilled, :attempt_one, @evidence)

    assert {:error, :unavailable} =
             W.complete(fulfilled, :attempt_one, put_elem(@evidence, 5, :other))
  end

  test "successful retry records the original receipt and repeated completion preserves history" do
    request = W.new(@binding)
    {:ok, running} = W.start(request, :first)
    {:ok, failed} = W.finish_attempt(running, :first, :technical_failure)
    {:ok, retrying} = W.start(failed, :second)
    assert retrying.right == :held_unconsumed

    {:ok, fulfilled} = W.complete(retrying, :second, @evidence)
    assert fulfilled.binding == request.binding
    assert fulfilled.right == :consumed_witness
    assert fulfilled.success == {:second, @evidence}
    assert fulfilled.attempts == %{first: :technical_failure, second: :succeeded}

    assert {:ok, ^fulfilled} = W.complete(fulfilled, :second, @evidence)
    assert {:ok, ^fulfilled} = W.complete(fulfilled, :second, @evidence)
  end

  test "only the original binding and current complete evidence can fulfil" do
    assert {:error, :unavailable} = W.new(put_elem(@binding, 1, :foreign_subject))
    {:ok, running} = W.start(W.new(@binding), :attempt_one)

    for changed_binding <- [
          put_elem(@binding, 0, :other_request),
          put_elem(@binding, 1, :foreign_subject),
          put_elem(@binding, 2, :superseded_basis),
          put_elem(@binding, 3, :foreign_right),
          put_elem(@binding, 4, :changed_receipt)
        ] do
      assert {:error, :unavailable} =
               W.complete(running, :attempt_one, put_elem(@evidence, 1, changed_binding))
    end

    assert {:error, :unavailable} =
             W.complete(running, :attempt_one, put_elem(@evidence, 2, :stale_authority))

    assert {:error, :unavailable} = W.complete(running, :attempt_one, put_elem(@evidence, 4, nil))
    assert running.status == :open
    assert running.right == :held_unconsumed
    assert {:ok, _} = W.complete(running, :attempt_one, @evidence)
  end

  test "terminal requests cannot reopen or accept late completion" do
    for outcome <- [:cancelled, :invalidated, :unfulfillable] do
      {:ok, running} = W.start(W.new(@binding), :attempt_one)
      {:ok, closed} = W.close(running, outcome)
      assert closed.status == outcome
      assert {:error, :unavailable} = W.start(closed, :attempt_two)
      assert {:error, :unavailable} = W.close(closed, :invalidated)
      assert {:error, :unavailable} = W.complete(closed, :attempt_one, @evidence)
      assert closed.right == :held_unconsumed
    end
  end

  test "cancellation keeps failed and in-flight attempts as historical evidence" do
    {:ok, running} = W.start(W.new(@binding), :first)
    {:ok, failed} = W.finish_attempt(running, :first, :technical_failure)
    {:ok, retrying} = W.start(failed, :second)
    assert {:ok, cancelled} = W.close(retrying, :cancelled)

    # The attempt values describe the history at closure, not permission to continue.
    assert %W{
             status: :cancelled,
             binding: @binding,
             right: :held_unconsumed,
             attempts: %{first: :technical_failure, second: :running},
             success: nil
           } = cancelled

    assert {:error, :unavailable} = W.finish_attempt(cancelled, :second, :technical_failure)
    assert {:error, :unavailable} = W.complete(cancelled, :second, @evidence)
    assert {:error, :unavailable} = W.start(cancelled, :third)
  end

  test "technical failure preserves the right and records a distinct attempt" do
    {:ok, running} = W.start(W.new(@binding), :attempt_one)
    {:ok, failed} = W.finish_attempt(running, :attempt_one, :technical_failure)
    assert failed.status == :open
    assert failed.right == :held_unconsumed
    assert failed.attempts == %{attempt_one: :technical_failure}
    assert {:error, :unavailable} = W.complete(failed, :attempt_one, @evidence)
    assert {:ok, next} = W.start(failed, :attempt_two)
    assert next.attempts == %{attempt_one: :technical_failure, attempt_two: :running}
    assert {:ok, _} = W.complete(next, :attempt_two, @evidence)
  end

  test "unknown outcome remains unresolved and cannot be blindly retried" do
    {:ok, running} = W.start(W.new(@binding), :attempt_one)
    {:ok, unknown} = W.finish_attempt(running, :attempt_one, :unknown)
    assert unknown.status == :open
    assert unknown.right == :held_unconsumed
    assert unknown.attempts == %{attempt_one: :unknown}
    assert {:error, :unresolved} = W.start(unknown, :attempt_two)
    assert {:error, :unavailable} = W.complete(unknown, :attempt_one, @evidence)
  end
end
