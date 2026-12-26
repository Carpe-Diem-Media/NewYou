if Mix.env() == :test do
  defmodule NewYou.Temperament.ReviewNoticeProjection do
    @moduledoc """
    TEST-only projection of an already accepted fictional additive review and its notice.

    Each sample names one distinct review decision, not a participant. A supplied notice
    must concern that exact decision. Its provider observation says nothing about whether
    a participant has read the notice. This module does not record a review, send a notice,
    read any records, or change the original result, profile selection or consent.
    """

    @samples [:sample_a, :sample_b]
    @notice_meanings %{
      pending: :unconfirmed,
      unknown: :unconfirmed,
      rejected_before_submission: :unsuccessful,
      bounced_or_failed: :unsuccessful,
      accepted: :provider_accepted,
      delivered: :provider_reported_delivered
    }

    @type notice ::
            :unconfirmed | :unsuccessful | :provider_accepted | :provider_reported_delivered

    @doc "Returns only the recorded-review and notice states; missing evidence is not delivery."
    @spec project(term(), term()) ::
            {:ok, %{review: :recorded, notice: notice()}} | {:error, :unavailable}
    def project({:accepted_additive_review, sample}, nil) when sample in @samples,
      do: recorded(:unconfirmed)

    def project(
          {:accepted_additive_review, sample},
          {:review_notice_observation, sample, observed}
        )
        when sample in @samples and is_map_key(@notice_meanings, observed),
        do: recorded(Map.fetch!(@notice_meanings, observed))

    def project(_review, _observation), do: {:error, :unavailable}

    defp recorded(notice), do: {:ok, %{review: :recorded, notice: notice}}
  end
end
