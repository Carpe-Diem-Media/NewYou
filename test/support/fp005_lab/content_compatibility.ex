defmodule FP005Lab.ContentCompatibility do
  @moduledoc """
  Value-only experiment, not a Content interface or an access decision.

  Inputs represent fictional snapshots supplied by a caller. No storage,
  publication, authorization, or lifecycle transition is performed here.
  """

  def pin(%{shared: shared, current: true, locales: %{en: en, af: af}})
      when is_binary(shared) and byte_size(shared) > 0 do
    if eligible_locale?(en, shared, :en) and eligible_locale?(af, shared, :af) do
      {:ok, %{shared: shared, en: en.id, af: af.id}}
    else
      {:error, :ineligible}
    end
  end

  def pin(_), do: {:error, :ineligible}

  # Reconstruction establishes identity only; it does not authorize use.
  def reconstruct(pin, snapshots) do
    if matching_snapshots(snapshots, pin, []) != [] do
      {:ok, pin}
    else
      {:error, :not_found}
    end
  end

  def current_use(pin, snapshots) do
    case matching_snapshots(snapshots, pin, []) do
      [snapshot] -> if pin(snapshot) == {:ok, pin}, do: :eligible, else: :ineligible
      _ -> :ineligible
    end
  end

  # Only a complete list is evidence; discard any match seen before a missing tail.
  defp matching_snapshots([], _pin, matches), do: matches

  defp matching_snapshots([snapshot | rest], pin, matches) do
    matches = if identity(snapshot) == {:ok, pin}, do: [snapshot | matches], else: matches
    matching_snapshots(rest, pin, matches)
  end

  defp matching_snapshots(_unavailable, _pin, _matches), do: []

  defp eligible_locale?(
         %{id: id, locale: locale, shared: shared, approved: true, current: true},
         shared,
         locale
       )
       when is_binary(id) and byte_size(id) > 0,
       do: true

  defp eligible_locale?(_, _, _), do: false

  defp identity(%{
         shared: shared,
         locales: %{
           en: %{id: en, locale: :en, shared: shared},
           af: %{id: af, locale: :af, shared: shared}
         }
       })
       when is_binary(shared) and byte_size(shared) > 0 and is_binary(en) and byte_size(en) > 0 and
              is_binary(af) and byte_size(af) > 0,
       do: {:ok, %{shared: shared, en: en, af: af}}

  defp identity(_), do: :error
end
