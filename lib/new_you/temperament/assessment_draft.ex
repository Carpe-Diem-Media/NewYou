defmodule NewYou.Temperament.AssessmentDraft do
  @moduledoc """
  Pure editing of a copy of an exact neutral candidate, with no publication or storage.

  The caller owns the trusted pin and the latest in-memory draft. A revision compares
  only with that supplied draft; it is not a lock or a durable version allocator.
  A locale meaning key is a structural identity, not proof of equivalent translation.
  """

  alias NewYou.Temperament.CandidatePackage

  @fields ~w(questions scored en af)
  @field_count length(@fields)
  @max_version 2_147_483_647
  @max_retired 640
  @invalid {:error, :invalid_draft}

  @enforce_keys [:parent, :pin, :form]
  defstruct [:parent, :pin, :form, revision: 0, retired: MapSet.new()]

  @opaque t :: %__MODULE__{}
  @type pin :: %{version: pos_integer(), digest: String.t()}
  @type prepared :: %{subject: map(), pin: pin(), parent_pin: pin()}

  @doc "Fork an exact eligible neutral package into an editable in-memory draft."
  @spec fork(term(), term()) :: {:ok, t()} | {:error, :invalid_draft}
  def fork(%{"version" => version} = parent, %{version: version, digest: digest} = pin)
      when map_size(pin) == 2 and is_binary(digest) and byte_size(digest) == 64 do
    case CandidatePackage.validate(parent) do
      {:ok, ^digest} ->
        {:ok, %__MODULE__{parent: parent, pin: pin, form: Map.take(parent, @fields)}}

      _ ->
        @invalid
    end
  end

  def fork(_, _), do: @invalid

  @doc "Read the editable fields and the current revision, without exposing retired IDs or the parent."
  @spec snapshot(t()) :: %{form: map(), revision: non_neg_integer()}
  def snapshot(%__MODULE__{form: form, revision: revision}), do: %{form: form, revision: revision}

  @doc """
  Save a complete bilingual form based on the supplied current revision.

  Stable IDs cannot change their declared meaning or reuse a retired ID. Weight
  proposals may be stored if structurally representable, but conversion may fail.
  An exact no-op preserves the revision. Option ordering is not in the format.
  """
  @spec save(t(), term(), term()) :: {:ok, t()} | {:error, :invalid_draft | :stale_draft}
  def save(%__MODULE__{revision: revision} = draft, revision, form) do
    with true <- editable?(draft.parent, form),
         {:ok, retired} <- retirement(draft.form, form, draft.retired) do
      if form === draft.form do
        {:ok, draft}
      else
        {:ok, %{draft | form: form, revision: revision + 1, retired: retired}}
      end
    else
      _ -> @invalid
    end
  end

  def save(%__MODULE__{}, _, _), do: {:error, :stale_draft}
  def save(_, _, _), do: @invalid

  @doc """
  Prepare a validated, plain successor package under an explicitly chosen newer version.

  No approval, persisted reservation or runtime activation follows from this calculation.
  Unsupported weights stay in the draft and are never coerced into unit scoring.
  """
  @spec prepare(t(), term(), term()) ::
          {:ok, prepared()} | {:error, :invalid_draft | :stale_draft | :invalid_candidate}
  def prepare(%__MODULE__{revision: revision} = draft, revision, version) do
    if is_integer(version) and version > draft.pin.version and version <= @max_version and
         draft.form !== Map.take(draft.parent, @fields) do
      subject = draft.parent |> Map.merge(draft.form) |> Map.replace!("version", version)

      with {:ok, digest} <- CandidatePackage.validate(subject) do
        {:ok,
         %{subject: subject, pin: %{version: version, digest: digest}, parent_pin: draft.pin}}
      end
    else
      @invalid
    end
  end

  def prepare(%__MODULE__{}, _, _), do: {:error, :stale_draft}
  def prepare(_, _, _), do: @invalid

  defp editable?(parent, %{"questions" => _, "scored" => _, "en" => _, "af" => _} = form)
       when map_size(form) == @field_count do
    empty?(form) or match?({:ok, _}, CandidatePackage.represent(Map.merge(parent, form)))
  end

  defp editable?(_, _), do: false

  defp empty?(form), do: form === %{"questions" => %{}, "scored" => [], "en" => %{}, "af" => %{}}

  defp retirement(previous, next, retired) do
    before = identities(previous["questions"])
    after_edit = identities(next["questions"])

    if compatible?(before, after_edit, retired) do
      removed = before |> Map.keys() |> Enum.reject(&Map.has_key?(after_edit, &1))
      next_retired = Enum.into(removed, retired)
      if MapSet.size(next_retired) <= @max_retired, do: {:ok, next_retired}, else: @invalid
    else
      @invalid
    end
  end

  defp identities(questions) do
    Enum.reduce(questions, %{}, fn {question_id, %{"options" => options}}, acc ->
      Enum.reduce(options, Map.put(acc, {:question, question_id}, :question), fn
        {option_id, %{"meaning" => meaning}}, ids ->
          Map.put(ids, {:option, question_id, option_id}, meaning)
      end)
    end)
  end

  defp compatible?(before, updated, retired) do
    Enum.all?(updated, fn {id, meaning} ->
      not MapSet.member?(retired, id) and Map.get(before, id, meaning) === meaning
    end)
  end
end
