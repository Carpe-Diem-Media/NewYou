defmodule FP005Lab.EditorialWorkflow do
  @moduledoc """
  TEST-only commands for the locked single-purchase workspace. The host supplies
  the authenticated synthetic actor, workspace version fence and clock.
  """
  alias FP005Lab.{Editorial, Media, Publication}

  @reviews %{"approve_en" => :en, "approve_af" => :af, "revoke_en" => :en, "revoke_af" => :af}

  @doc "Seeds the published bilingual fixture for one purchase."
  @spec new(String.t()) :: map()
  def new(scope) do
    media = Media.new(scope)
    titles = %{"shared-1" => %{en: "Your week", af: "Jou week"}}
    initial = Editorial.example_state() |> Map.put(:schedule, nil)

    editorial =
      Map.merge(initial, %{
        item: scope,
        media: media,
        actors: %{},
        corrections: %{},
        subjects: %{},
        reviews: %{},
        audit: []
      })

    state = %{editorial: editorial, titles: titles}
    state = bind_cut(state, "shared-1", :fixture)

    Enum.reduce([:en, :af], state, fn locale, s ->
      record_review(s, "shared-1", locale, :fixture, nil)
    end)
  end

  @doc "Applies a staff command. The first successful command binds each synthetic role to its UUID."
  @spec command(map(), map(), String.t(), map(), integer()) :: {:ok, map()} | {:error, atom()}
  def command(
        %{editorial: %{item: scope} = e} = state,
        %{id: id, role: role, scope: scope} = actor,
        action,
        params,
        now
      )
      when is_binary(id) and is_map(params) and is_integer(now) do
    if match?({:ok, ^id}, Ecto.UUID.cast(id)) and bound?(e.actors, role, id) do
      with {:ok, updated} when updated != state <- dispatch(state, actor, action, params, now) do
        updated = put_in(updated.editorial.actors[role], id)

        event = %{
          actor: id,
          role: role,
          action: action,
          at: now,
          target: subject(updated, action, params, e)
        }

        {:ok, update_in(updated.editorial.audit, &[event | &1])}
      end
    else
      {:error, :denied}
    end
  end

  def command(_, _, _, _, _), do: {:error, :denied}

  defp bound?(actors, role, id) do
    case Map.fetch(actors, role) do
      :error -> id not in Map.values(actors)
      {:ok, bound_id} -> bound_id == id
    end
  end

  @doc "Rechecks Content eligibility for a published pin. Workspace owns participant access."
  @spec available?(map(), String.t() | nil, integer()) :: boolean()
  def available?(%{editorial: e} = s, key, now) do
    (current(e) == key or Enum.any?(e.history, &(&1.shared == key))) and
      eligible?(s, key, now)
  end

  @doc "Only a chain of explicit corrections can replace a purchased edition."
  @spec repairable?(map(), String.t(), integer()) :: boolean()
  def repairable?(s, purchased, now), do: match?({:ok, _}, repair_cut(s, purchased, now))

  @doc "Returns the eligible final correction even after an unrelated publication."
  @spec repair_cut(map(), String.t(), integer()) :: {:ok, map()} | {:error, :denied}
  def repair_cut(%{editorial: e} = s, purchased, now) do
    target = final_cut(e.corrections, purchased)

    if target != purchased and available?(s, target, now),
      do: {:ok, e.cuts[target]},
      else: {:error, :denied}
  end

  # Each correction points to a newer immutable revision.
  defp final_cut(corrections, key) do
    case corrections[key] do
      nil -> key
      successor -> final_cut(corrections, successor)
    end
  end

  @doc "Projects review and activation status without returning protected media bytes."
  @spec view(map(), atom(), integer()) :: map()
  def view(%{editorial: e} = s, role, now) when role in [:editor, :reviewer, :publisher] do
    key = latest(e)

    %{
      role: role,
      revision: e.revision,
      published: not is_nil(e.current),
      draft: s.titles[key],
      target: key,
      current: current(e),
      available: available?(s, current(e), now),
      approved_en: approved?(s, key, :en, now),
      approved_af: approved?(s, key, :af, now),
      schedule: e.schedule,
      media_allowed: Media.allowed?(e.media, e.item, e.media.id, now)
    }
  end

  def view(_, _, _), do: %{}

  defp dispatch(
         %{editorial: e} = s,
         %{role: :editor} = actor,
         "save",
         %{"en" => en, "af" => af} = p,
         _now
       ) do
    revision = e.revision + 1
    key = "shared-#{revision}"

    with true <- Enum.all?([en, af], &title?/1),
         :ok <- expected(p, "revision", e.revision),
         {:ok, draft} <- Publication.save(e, e.revision, actor),
         {:ok, cut} <-
           Publication.cut(draft, revision, key, "en-#{revision}", "af-#{revision}", actor) do
      updated = %{s | editorial: cut, titles: Map.put(s.titles, key, %{en: en, af: af})}
      {:ok, bind_cut(updated, key, actor.id)}
    else
      false -> {:error, :invalid}
      error -> error
    end
  end

  defp dispatch(%{editorial: e} = s, %{role: :reviewer} = actor, action, p, now)
       when is_map_key(@reviews, action) do
    key = Map.get(p, "target", latest(e))
    locale = @reviews[action]

    cond do
      not intact?(s, key) or retired?(e, key) ->
        {:error, :stale}

      String.starts_with?(action, "approve") ->
        with {:ok, expiry} <- expiry(p, now),
             {:ok, updated} <- Publication.approve(e, key, locale, actor) do
          {:ok, record_review(%{s | editorial: updated}, key, locale, actor.id, expiry)}
        end

      true ->
        with {:ok, updated} <- Publication.revoke(e, key, locale, actor) do
          {:ok, %{s | editorial: %{updated | reviews: Map.delete(e.reviews, {key, locale})}}}
        end
    end
  end

  defp dispatch(%{editorial: e} = s, %{role: :publisher} = actor, action, p, now)
       when action in ["publish", "schedule", "correct"] do
    key = Map.get(p, "target", latest(e))
    previous = current(e)

    cond do
      key != latest(e) or key == previous or retired?(e, key) or
          (action == "correct" and is_nil(previous)) ->
        {:error, :stale}

      not eligible?(s, key, now) ->
        {:error, :ineligible}

      true ->
        with :ok <- expected(p, "predecessor", previous),
             {:ok, due} <- due(action, p, now),
             {:ok, scheduled} <- Editorial.schedule(e, key, previous, due, actor) do
          release(s, scheduled, action, now)
        end
    end
  end

  defp dispatch(%{editorial: %{schedule: nil}}, %{role: :publisher}, "execute", _, _),
    do: {:error, :no_schedule}

  defp dispatch(%{editorial: e} = s, %{role: :publisher}, "execute", p, now) do
    schedule = e.schedule
    key = schedule.target

    cond do
      Map.get(p, "target", key) != key -> {:error, :stale}
      schedule.applied -> {:ok, s}
      now < schedule.due -> {:error, :not_due}
      current(e) != schedule.predecessor -> {:error, :stale}
      not eligible?(s, key, now) -> {:error, :ineligible}
      true -> release(s, e, "execute", now)
    end
  end

  defp dispatch(%{editorial: e} = s, %{role: :publisher} = actor, "withdraw", p, _) do
    key = Map.get(p, "target", current(e))

    with true <- is_binary(key),
         {:ok, updated} <- Publication.withdraw(e, key, {:withdraw, key}, actor) do
      {:ok, %{s | editorial: updated}}
    else
      false -> {:error, :stale}
      error -> error
    end
  end

  defp dispatch(s, %{role: :publisher}, action, _, _)
       when action in ["revoke_media", "restore_media"] do
    rights = if action == "restore_media", do: :granted, else: :revoked
    {:ok, put_in(s.editorial.media.rights, rights)}
  end

  defp dispatch(_, _, _, _, _), do: {:error, :denied}

  defp release(s, scheduled, "schedule", _now), do: {:ok, %{s | editorial: scheduled}}

  defp release(s, scheduled, action, now) do
    with {:ok, published} <- Editorial.execute(scheduled, now) do
      result =
        if action == "correct",
          do:
            put_in(
              published.corrections[scheduled.schedule.predecessor],
              scheduled.schedule.target
            ),
          else: published

      {:ok, %{s | editorial: result}}
    end
  end

  defp eligible?(%{editorial: e} = s, key, now) do
    intact?(s, key) and not retired?(e, key) and
      Media.allowed?(e.media, e.item, e.subjects[key].media, now) and
      Enum.all?([:en, :af], &approved?(s, key, &1, now))
  end

  defp retired?(e, key), do: key in Map.values(e.withdrawals) or Map.has_key?(e.corrections, key)

  defp bind_cut(%{editorial: e} = s, key, author) do
    put_in(s.editorial.subjects[key], %{
      author: author,
      media: e.media.id,
      titles: s.titles[key],
      en: e.cuts[key].locales.en.id,
      af: e.cuts[key].locales.af.id
    })
  end

  defp intact?(%{editorial: e} = s, key) do
    case e.subjects[key] do
      nil ->
        false

      subject ->
        subject.titles == s.titles[key] and subject.en == e.cuts[key].locales.en.id and
          subject.af == e.cuts[key].locales.af.id
    end
  end

  defp record_review(s, key, locale, reviewer, expiry) do
    put_in(s.editorial.reviews[{key, locale}], %{
      reviewer: reviewer,
      expires_at: expiry,
      subject: s.editorial.subjects[key]
    })
  end

  defp approved?(%{editorial: e}, key, locale, now) do
    case e.reviews[{key, locale}] do
      nil ->
        false

      review ->
        review.subject == e.subjects[key] and e.cuts[key].locales[locale].approved and
          (is_nil(review.expires_at) or now < review.expires_at)
    end
  end

  defp subject(s, "save", _, _), do: latest(s.editorial)
  defp subject(_, "withdraw", params, e), do: Map.get(params, "target", current(e))
  defp subject(_, "execute", _, e), do: e.schedule.target
  defp subject(_, action, _, e) when action in ["restore_media", "revoke_media"], do: e.media.id
  defp subject(_, _, p, e), do: Map.get(p, "target", latest(e))

  defp latest(e), do: "shared-#{e.revision}"
  defp current(e), do: e.current && e.current.shared

  defp title?(title),
    do:
      is_binary(title) and byte_size(title) <= 120 and String.valid?(title) and
        String.trim(title) != ""

  defp expected(p, field, value) do
    if Map.get(p, field, value) in [value, to_string(value)], do: :ok, else: {:error, :stale}
  end

  defp expiry(%{"expires_at" => time}, now), do: future(time, now)
  defp expiry(_, _), do: {:ok, nil}

  defp due("schedule", %{"utc" => <<date::binary-size(16)>>}, now) do
    case DateTime.from_iso8601(date <> ":00Z") do
      {:ok, time, 0} -> future(DateTime.to_unix(time), now)
      _ -> {:error, :invalid}
    end
  end

  defp due("schedule", p, now), do: future(p["due"], now)
  defp due(_, _, now), do: {:ok, now}

  defp future(value, now) when is_integer(value) and value > now and value <= 253_402_300_799,
    do: {:ok, value}

  defp future(value, now) when is_binary(value) do
    case Integer.parse(value) do
      {time, ""} -> future(time, now)
      _ -> {:error, :invalid}
    end
  end

  defp future(_, _), do: {:error, :invalid}
end
