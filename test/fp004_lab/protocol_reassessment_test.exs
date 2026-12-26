if System.get_env("FP005_REASSESSMENT") == "1" do
  System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

  defmodule NewYou.FP004Lab.ProtocolReassessmentTest do
    use ExUnit.Case, async: false
    alias Ecto.Adapters.SQL.Sandbox
    alias NewYou.{FP004Lab, Repo}
    alias NewYou.FP004Lab.{Fixture, Protocol}

    setup_all do
      :ok = Fixture.migrate()
      Protocol.Fixture.migrate()
    end

    test "a fresh intent appends a receipt even for repeated outcomes; retry is idempotent" do
      :ok = Sandbox.checkout(Repo, sandbox: false)
      subject = Fixture.subject()
      assert {:ok, _} = FP004Lab.write(subject.subject, subject.credentials, subject.input)
      :ok = Protocol.setup(:scope_b, :owner_b, {subject.subject, subject.credentials.right})
      :ok = Protocol.approve(:scope_b, :owner_b, 1, DateTime.add(DateTime.utc_now(), 3600))
      :ok = Protocol.activate(:scope_b, :owner_b, 1)

      review = fn op, previous, kind ->
        Protocol.reassess_fixture(
          {subject.subject, subject.credentials},
          {:scope_b, :owner_b, 1},
          {op, previous, kind},
          :keep
        )
      end

      other = Fixture.subject()
      assert {:ok, _} = FP004Lab.write(other.subject, other.credentials, other.input)

      assert {:error, :denied} =
               Protocol.reassess_fixture(
                 {other.subject, other.credentials},
                 {:scope_b, :owner_b, 1},
                 {Ecto.UUID.generate(), nil, :d},
                 :keep
               )

      assert {:ok, []} = Protocol.history(:scope_b, :owner_b)

      op = Ecto.UUID.generate()
      assert {:ok, first} = review.(op, nil, :d)
      assert {:ok, ^first} = review.(op, nil, :d)

      assert {:ok, second} = review.(Ecto.UUID.generate(), first.id, :d)
      refute second.id == first.id
      assert {:error, :denied} = review.(op, nil, :d)
      op3 = Ecto.UUID.generate()
      assert {:ok, third} = review.(op3, second.id, :c)
      changed = %{subject.input | operation_id: Ecto.UUID.generate()}
      assert {:ok, _} = FP004Lab.write(subject.subject, subject.credentials, changed)
      assert {:error, :denied} = review.(op3, second.id, :c)
      op4 = Ecto.UUID.generate()
      assert {:ok, fourth} = review.(op4, third.id, :d)
      assert {:ok, ^fourth} = review.(op4, third.id, :d)
      refute Enum.any?([first, second, third], &(&1.id == fourth.id))
      assert first.outcome == fourth.outcome
      assert {:ok, history} = Protocol.history(:scope_b, :owner_b)
      assert MapSet.new(history, & &1.id) == MapSet.new([first, second, third, fourth], & &1.id)
    end
  end
end
