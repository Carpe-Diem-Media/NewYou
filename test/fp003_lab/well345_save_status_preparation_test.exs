# Synthetic planning witness; no application or database calls.
defmodule FP003Lab.Well345SaveStatusPreparationTest do
  use ExUnit.Case, async: true

  # Labels point to the exact WELL-345 copy rows. The fixture never renders copy
  # or supplies publication/locale eligibility itself.
  @valid_locales [:en, :af]
  @fake_attempt :fixture_attempt_a
  @fake_publication :fixture_neutral_publication_a
  @previous :fixture_revision_one
  @edit :fixture_edit_a
  @claim :fixture_original_hold

  defp pending(locale) when locale in @valid_locales do
    %{
      attempt: @fake_attempt,
      publication: @fake_publication,
      locale: locale,
      revision: 7,
      edit: @edit,
      previous: @previous
    }
  end

  defp mock_receipt(pending, changes \\ %{}) do
    Map.merge(
      %{
        attempt: pending.attempt,
        publication: pending.publication,
        locale: pending.locale,
        revision: pending.revision + 1,
        matches_edit: pending.edit,
        claim: @claim
      },
      changes
    )
  end

  # This is a tiny acceptance oracle for fictional observation records, not an
  # application adapter. In particular, matches_edit is an assertion label,
  # not a proposed owner field or a decision the browser/URL can supply.
  defp expected_copy(:pending, _), do: :save_in_progress
  defp expected_copy(:connection_lost, _), do: :save_uncertain
  defp expected_copy(:authoritative_reject, _), do: :save_confirmed_unsuccessful
  defp expected_copy(:generic_unavailable, _), do: :generic_unavailable
  defp expected_copy({:authorized_status, :expired}, _), do: :confirmed_expiry

  defp expected_copy({kind, receipt}, pending)
       when kind in [:matching_commit_observed, :fresh_authorized_read] do
    if same_attempt?(receipt, pending) do
      classify_observation(kind, receipt, pending)
    else
      :generic_unavailable
    end
  end

  defp same_attempt?(receipt, pending),
    do:
      receipt.attempt == pending.attempt and receipt.publication == pending.publication and
        receipt.locale == pending.locale

  defp classify_observation(kind, receipt, pending) do
    cond do
      receipt.revision == pending.revision + 1 and receipt.matches_edit == pending.edit ->
        :save_confirmed

      kind == :fresh_authorized_read and receipt.revision > pending.revision ->
        :changes_saved_elsewhere

      true ->
        :save_uncertain
    end
  end

  for locale <- @valid_locales do
    test "#{locale}: pending and disconnect differ from confirmation of a matching fictional receipt" do
      p = pending(unquote(locale))
      receipt = mock_receipt(p)

      assert :save_in_progress == expected_copy(:pending, p)
      assert :save_uncertain == expected_copy(:connection_lost, p)
      assert :save_confirmed == expected_copy({:matching_commit_observed, receipt}, p)
      assert :save_confirmed == expected_copy({:fresh_authorized_read, receipt}, p)
      assert receipt.revision == p.revision + 1
      assert receipt.claim == @claim
    end

    test "#{locale}: with the same edit, only the exact next revision confirms the save" do
      p = pending(unquote(locale))
      same_edit = mock_receipt(p)

      for {offset, commit_status, read_status} <- [
            {0, :save_uncertain, :save_uncertain},
            {1, :save_confirmed, :save_confirmed},
            {2, :save_uncertain, :changes_saved_elsewhere}
          ] do
        receipt = %{same_edit | revision: p.revision + offset}
        assert expected_copy({:matching_commit_observed, receipt}, p) == commit_status
        assert expected_copy({:fresh_authorized_read, receipt}, p) == read_status
      end
    end

    test "#{locale}: lost response needs a new authorized read, not existing saved work" do
      p = pending(unquote(locale))
      prior = mock_receipt(p, %{revision: p.revision, matches_edit: p.previous})
      later = mock_receipt(p, %{revision: p.revision + 2, matches_edit: :fixture_edit_b})

      assert :save_uncertain == expected_copy({:fresh_authorized_read, prior}, p)
      assert :save_uncertain == expected_copy({:matching_commit_observed, later}, p)
      assert :changes_saved_elsewhere == expected_copy({:fresh_authorized_read, later}, p)
    end

    test "#{locale}: a one-step-newer revision for another edit never confirms this save" do
      p = pending(unquote(locale))
      next_other_edit = mock_receipt(p, %{matches_edit: :fixture_edit_b})

      assert next_other_edit.revision == p.revision + 1
      assert :save_uncertain == expected_copy({:matching_commit_observed, next_other_edit}, p)

      assert :changes_saved_elsewhere ==
               expected_copy({:fresh_authorized_read, next_other_edit}, p)
    end

    test "#{locale}: wrong attempt, publication or locale is unavailable in each observation" do
      p = pending(unquote(locale))
      other_locale = if p.locale == :en, do: :af, else: :en

      for change <- [
            %{attempt: :fixture_attempt_b},
            %{publication: :fixture_neutral_publication_b},
            %{locale: other_locale}
          ] do
        other_source = mock_receipt(p, change)
        assert :generic_unavailable == expected_copy({:matching_commit_observed, other_source}, p)
        assert :generic_unavailable == expected_copy({:fresh_authorized_read, other_source}, p)
      end
    end

    test "#{locale}: explicit write failure, generic unavailability and verified expiry differ" do
      p = pending(unquote(locale))
      assert :save_confirmed_unsuccessful == expected_copy(:authoritative_reject, p)
      assert :generic_unavailable == expected_copy(:generic_unavailable, p)
      assert :confirmed_expiry == expected_copy({:authorized_status, :expired}, p)
    end
  end
end
