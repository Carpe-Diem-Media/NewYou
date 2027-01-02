defmodule NewYou.PrivateAssessmentSourceFixture do
  @moduledoc """
  Local-only preparation for an independently authorized external TEST source.

  The caller supplies the owner-private directory and independently verified
  packet, method and original DOCX digests, not a request or uploaded file.
  Only fixed filenames, bounded reads, exact hashes, a strict owner-private
  directory and regular owner-private files are accepted. The earlier
  independent source extraction/semantic review remains a prerequisite; this
  loader does not approve a methodology or infer equivalence.

  The exact receipt is installed only around an isolated TEST fixture, before
  owner operations begin, and restored even on failure. Never call concurrently
  with a different registry fixture. No production or HTTP entry point exists.
  """

  import Bitwise

  @registry :external_assessment_source_receipts
  @invalid {:error, :invalid_private_source}
  @packet_limit 262_144
  @docx_limit 1_048_576
  @identity_fields [:type, :mode, :uid, :inode, :major_device, :minor_device, :size]

  defmodule Prepared do
    @moduledoc false
    @derive {Inspect, only: []}
    @enforce_keys [:subject, :candidate_digest]
    defstruct @enforce_keys
    @opaque t :: %__MODULE__{subject: map(), candidate_digest: String.t()}
  end

  @doc "Read only preverified local source files and derive the exact immutable candidate."
  @spec prepare(term(), term()) :: {:ok, Prepared.t()} | {:error, :invalid_private_source}
  def prepare(
        root,
        %{
          packet_digest: packet_digest,
          method_digest: method_digest,
          locale_digests: %{"en" => en, "af" => af} = locales
        } = expected
      )
      when is_binary(root) and byte_size(root) in 1..4096 and
             map_size(expected) == 3 and map_size(locales) == 2 do
    with true <- Enum.all?([packet_digest, method_digest, en, af], &digest?/1),
         {:ok, uid} <- private_root(root),
         {:ok, packet} <-
           verified_read(root, "private-source-packet.json", uid, @packet_limit, packet_digest),
         {:ok, _} <- verified_read(root, "source-en.docx", uid, @docx_limit, en),
         {:ok, _} <- verified_read(root, "source-af.docx", uid, @docx_limit, af),
         {:ok, decoded} <- Jason.decode(packet),
         {:ok, subject} <- subject(decoded, expected) do
      {:ok, %Prepared{subject: subject, candidate_digest: hash(subject)}}
    else
      _ -> @invalid
    end
  rescue
    _ -> @invalid
  end

  def prepare(_, _), do: @invalid

  @doc """
  Bind only this prepared candidate to the synthetic owner's local TEST
  receipt. The callback receives the closed subject; existing domain APIs
  still perform current role, exact subject, audit and transition checks.
  """
  @spec with_registration(Prepared.t(), String.t(), (map() -> term())) :: term()
  def with_registration(%Prepared{subject: subject, candidate_digest: digest}, author, fun)
      when is_function(fun, 1) do
    receipt = subject["receipt"]

    entry = %{
      author_id: author,
      ticket: "WELL-607",
      version: subject["version"],
      candidate_digest: digest,
      packet_digest: receipt["packet_digest"],
      method_id: receipt["method_id"],
      method_version: receipt["method_version"],
      method_digest: receipt["method_digest"],
      locale_digests: receipt["locale_digests"]
    }

    previous = Application.fetch_env(:new_you, @registry)

    try do
      Application.put_env(:new_you, @registry, %{receipt["id"] => entry})

      case NewYou.Temperament.CandidatePackage.validate_application(subject, author) do
        {:ok, ^digest} -> fun.(subject)
        _ -> @invalid
      end
    after
      case previous do
        {:ok, value} -> Application.put_env(:new_you, @registry, value)
        :error -> Application.delete_env(:new_you, @registry)
      end
    end
  end

  defp private_root(root) do
    with true <- Path.type(root) == :absolute and Path.expand(root) == root,
         true <- directory_ancestors?(Path.split(root)),
         {:ok, %{type: :directory, uid: uid, mode: mode}} <- File.lstat(root),
         {:ok, %{uid: ^uid}} <- File.stat(System.user_home!()),
         true <- (mode &&& 0o077) == 0 do
      {:ok, uid}
    else
      _ -> @invalid
    end
  end

  defp directory_ancestors?([root | rest]), do: directory_ancestors?(rest, root)
  defp directory_ancestors?([], _), do: true

  defp directory_ancestors?([component | rest], parent) do
    path = Path.join(parent, component)

    case File.lstat(path) do
      {:ok, %{type: :directory}} -> directory_ancestors?(rest, path)
      _ -> false
    end
  end

  defp verified_read(root, name, uid, limit, digest) do
    path = Path.join(root, name)

    with {:ok, before} <- File.lstat(path),
         true <- private_file?(before, uid, limit),
         {:ok, bytes} <- bounded_read(path, limit),
         true <- byte_size(bytes) == before.size,
         {:ok, after_read} <- File.lstat(path),
         true <- Map.take(before, @identity_fields) === Map.take(after_read, @identity_fields),
         true <- hash_bytes(bytes) === digest do
      {:ok, bytes}
    else
      _ -> @invalid
    end
  end

  defp private_file?(%{type: :regular, uid: uid, size: size, mode: mode}, uid, limit),
    do: size in 1..limit and (mode &&& 0o077) == 0

  defp private_file?(_, _, _), do: false

  defp bounded_read(path, limit) do
    case File.open(path, [:read, :binary], &IO.binread(&1, limit + 1)) do
      {:ok, bytes} when is_binary(bytes) and byte_size(bytes) <= limit -> {:ok, bytes}
      _ -> @invalid
    end
  end

  defp subject(
         %{
           "method" => method,
           "questions_by_locale" => %{"en" => en, "af" => af},
           "source_documents" => %{"en" => %{"sha256" => en_sha}, "af" => %{"sha256" => af_sha}}
         },
         %{
           packet_digest: packet_digest,
           method_digest: method_digest,
           locale_digests: %{"en" => en_sha, "af" => af_sha} = locales
         }
       ) do
    with {:ok, exact} <- semantic_method(method, locales),
         true <- hash(exact) === method_digest,
         {:ok, variants} <- locale_variants(exact.questions, en, af) do
      {:ok,
       %{
         "source" => "external-test-v1",
         "requirements" => ~w(methodology content en af editorial),
         "version" => 1,
         "policy" => %{"kind" => "equal-unit-v1", "axes" => exact.axes},
         "scored" => Enum.sort(Map.keys(exact.questions)),
         "questions" => questions(exact.questions),
         "en" => variants["en"],
         "af" => variants["af"],
         "tie_breaks" => [],
         "distance_thresholds" => [],
         "receipt" => %{
           "id" => "private_source_" <> String.slice(packet_digest, 0, 16),
           "ticket" => "WELL-607",
           "packet_digest" => packet_digest,
           "method_id" => exact.id,
           "method_version" => exact.version,
           "method_digest" => method_digest,
           "locale_digests" => locales
         }
       }}
    else
      _ -> @invalid
    end
  end

  defp subject(_, _), do: @invalid

  defp semantic_method(
         %{
           "id" => id,
           "version" => version,
           "policy" => "equal_unit",
           "axes" => [_, _, _, _] = axes,
           "locale_digests" => locales,
           "questions" => questions
         } = method,
         locales
       )
       when map_size(method) == 6 and is_integer(version) and version > 0 and
              is_map(questions) and map_size(questions) in 1..128,
       do:
         {:ok,
          %{
            id: id,
            version: version,
            policy: :equal_unit,
            axes: axes,
            locale_digests: locales,
            questions: questions
          }}

  defp semantic_method(_, _), do: @invalid

  defp questions(semantic) do
    Map.new(semantic, fn {qid, axes} ->
      options =
        Map.new(axes, fn {oid, axis} ->
          {oid, %{"weight" => 1, "meaning" => oid, "contributions" => %{axis => 1}}}
        end)

      {qid, %{"weight" => 1, "options" => options}}
    end)
  end

  defp locale_variants(questions, en, af) do
    with {:ok, en_rows} <- variant(questions, en),
         {:ok, af_rows} <- variant(questions, af) do
      {:ok, %{"en" => en_rows, "af" => af_rows}}
    else
      _ -> @invalid
    end
  end

  defp variant(questions, source)
       when is_map(source) and map_size(source) == map_size(questions) do
    Enum.reduce_while(questions, {:ok, %{}}, fn {qid, axes}, {:ok, acc} ->
      case variant_question(axes, source[qid]) do
        {:ok, row} -> {:cont, {:ok, Map.put(acc, qid, row)}}
        _ -> {:halt, @invalid}
      end
    end)
  end

  defp variant(_, _), do: @invalid

  defp variant_question(axes, %{"label" => label, "options" => options})
       when is_binary(label) and is_map(options) and map_size(options) == map_size(axes) do
    choices =
      Enum.reduce_while(axes, {:ok, %{}}, fn {oid, axis}, {:ok, acc} ->
        case options[oid] do
          %{"label" => text, "axis" => ^axis} when is_binary(text) ->
            {:cont, {:ok, Map.put(acc, oid, %{"text" => text, "meaning" => oid})}}

          _ ->
            {:halt, @invalid}
        end
      end)

    with {:ok, rows} <- choices, do: {:ok, %{"text" => label, "options" => rows}}
  end

  defp variant_question(_, _), do: @invalid

  defp digest?(value),
    do: is_binary(value) and byte_size(value) == 64 and Regex.match?(~r/\A[0-9a-f]{64}\z/, value)

  defp hash(value), do: hash_bytes(:erlang.term_to_binary(value, [:deterministic]))
  defp hash_bytes(value), do: :crypto.hash(:sha256, value) |> Base.encode16(case: :lower)
end
