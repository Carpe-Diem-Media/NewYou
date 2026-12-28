defmodule NewYou.Temperament.ReviewNoticeProjectionTest do
  use ExUnit.Case, async: true

  alias NewYou.Communications.DeliveryAttempt
  alias NewYou.Temperament.ReviewNoticeProjection

  @expected %{
    pending: :unconfirmed,
    unknown: :unconfirmed,
    rejected_before_submission: :unsuccessful,
    bounced_or_failed: :unsuccessful,
    accepted: :provider_accepted,
    delivered: :provider_reported_delivered
  }

  test "an accepted additive review alone never confirms a notice" do
    for sample <- [:sample_a, :sample_b] do
      assert ReviewNoticeProjection.project({:accepted_additive_review, sample}, nil) ==
               {:ok, %{review: :recorded, notice: :unconfirmed}}
    end
  end

  test "each recognised provider observation projects only its own bounded meaning" do
    attribute = Ash.Resource.Info.attribute(DeliveryAttempt, :provider_observation)
    assert Enum.sort(attribute.constraints[:one_of]) == Enum.sort(Map.keys(@expected))

    for sample <- [:sample_a, :sample_b], {observation, meaning} <- @expected do
      review = {:accepted_additive_review, sample}
      evidence = {:review_notice_observation, sample, observation}

      assert ReviewNoticeProjection.project(review, evidence) ==
               {:ok, %{review: :recorded, notice: meaning}}
    end
  end

  test "the purpose and exact review must match; invalid evidence is not the same as no evidence" do
    review = {:accepted_additive_review, :sample_a}

    for invalid <- [
          {:review_notice_observation, :sample_b, :delivered},
          {:other_notice, :sample_a, :delivered},
          {:review_notice_observation, :sample_a, :read},
          {:review_notice_observation, :sample_a, :delivered, "private fixture note"},
          %{review: :sample_a, read?: true},
          :invalid
        ] do
      assert ReviewNoticeProjection.project(review, invalid) == {:error, :unavailable}
    end
  end

  test "only the closed accepted review shape is allowed" do
    for invalid <- [
          {:suggested_review, :sample_a},
          {:accepted_additive_review, :unknown},
          {:accepted_additive_review, :sample_a, :selected},
          %{review: :sample_a, note: "private fixture note"},
          nil
        ] do
      assert ReviewNoticeProjection.project(invalid, nil) == {:error, :unavailable}

      assert ReviewNoticeProjection.project(
               invalid,
               {:review_notice_observation, :sample_a, :delivered}
             ) ==
               {:error, :unavailable}
    end
  end

  test "repeated projection does not retain a previous notice or convert it into a read receipt" do
    review = {:accepted_additive_review, :sample_b}
    evidence = {:review_notice_observation, :sample_b, :delivered}
    expected = {:ok, %{review: :recorded, notice: :provider_reported_delivered}}
    assert ReviewNoticeProjection.project(review, evidence) == expected

    assert ReviewNoticeProjection.project(review, nil) ==
             {:ok, %{review: :recorded, notice: :unconfirmed}}

    assert ReviewNoticeProjection.project(review, evidence) == expected
  end
end
