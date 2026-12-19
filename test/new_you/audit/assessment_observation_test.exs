defmodule NewYou.Audit.AssessmentObservationTest do
  use ExUnit.Case, async: true

  alias NewYou.Audit.AssessmentObservation

  @id "00000000-0000-7000-8000-000000000001"
  @other "00000000-0000-7000-8000-000000000002"
  @recorded_at ~U[2026-12-19 04:00:00.000000Z]

  test "only successful explicit absence means pending" do
    assert {:ok, :pending} = AssessmentObservation.project(@id, {:ok, nil})

    for result <- [nil, {:error, :timeout}, {:error, {:private, "sentinel"}}, {:ok, %{}}] do
      assert {:error, :unavailable} = AssessmentObservation.project(@id, result)
    end

    assert {:error, :unavailable} = AssessmentObservation.project(nil, {:ok, nil})
  end

  test "recorded server handoff and unknown stay separate in a three-field receipt" do
    for observation <- [:unknown, :response_sent] do
      expected = record(observation)
      full = Map.merge(expected, %{private_fixture: "canary", extra: %{state: :delivered}})

      assert {:ok, ^expected} = AssessmentObservation.project(@id, {:ok, full})
      assert {:ok, ^expected} = AssessmentObservation.project(@id, {:ok, full})
    end
  end

  test "unbound, malformed or unsupported outcome rows never claim receipt or delivery" do
    stored = record(:response_sent)

    for row <- [
          %{stored | disclosure_id: @other},
          %{stored | observation: :delivered},
          %{stored | observation: "response_sent"},
          %{stored | recorded_at: nil},
          Map.delete(stored, :recorded_at)
        ] do
      assert {:error, :unavailable} = AssessmentObservation.project(@id, {:ok, row})
    end
  end

  defp record(observation) do
    %{disclosure_id: @id, observation: observation, recorded_at: @recorded_at}
  end
end
