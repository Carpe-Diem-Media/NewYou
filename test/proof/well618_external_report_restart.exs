defmodule NewYou.Proof.Well618ExternalReportRestart do
  @moduledoc false

  alias NewYou.ExternalAssessmentFixtures
  alias NewYou.Temperament.CandidatePackage

  @source :external_assessment_source_receipts
  @recipient :external_assessment_participant_receipts
  @receipt_id "fictional_source_receipt"
  @cuts ~w(before after retry deny_source deny_recipient deny_current)
  @max_input 16_384

  # This standalone TEST child receives only the trusted parent fixture's one
  # bounded JSON line. No arbitrary term/atom decoding or real source text.
  def input(raw) when is_binary(raw) and byte_size(raw) <= @max_input + 1 do
    with {:ok,
          %{
            "id" => id,
            "cut" => cut,
            "credentials" => credentials,
            "fixture_key" => encoded,
            "source_registration" => source,
            "recipient_receipt" => recipient
          } = fields} <- Jason.decode(raw),
         true <- map_size(fields) == 6 and uuid?(id) and cut in @cuts,
         {:ok, auth} <- credentials(credentials),
         true <- is_binary(encoded) and byte_size(encoded) == 44,
         {:ok, key} when byte_size(key) == 32 <- Base.decode64(encoded),
         {:ok, source} <- source_registration(source),
         {:ok, recipient} <- recipient_receipt(recipient),
         :ok <- matching_source(source, recipient) do
      {:ok,
       %{id: id, cut: cut, credentials: auth, key: key, source: source, recipient: recipient}}
    else
      _ -> :error
    end
  end

  def input(_), do: :error

  defp credentials(%{"session_id" => id, "token" => token} = fields)
       when map_size(fields) == 2 and is_binary(token) and byte_size(token) in 1..8192 do
    if uuid?(id), do: {:ok, %{session_id: id, token: token}}, else: :error
  end

  defp credentials(_), do: :error

  defp source_registration(
         %{
           @receipt_id =>
             %{
               "author_id" => author,
               "ticket" => "WELL-607",
               "version" => 1,
               "candidate_digest" => candidate_digest,
               "packet_digest" => packet_digest,
               "method_id" => "fictional_package",
               "method_version" => 1,
               "method_digest" => method_digest,
               "locale_digests" => %{"en" => en, "af" => af} = locales
             } = registration
         } = source
       )
       when map_size(source) == 1 and map_size(registration) == 9 and map_size(locales) == 2 do
    if uuid?(author) and digest?(candidate_digest) and digest?(method_digest) and
         packet_digest == String.duplicate("c", 64) and en == String.duplicate("a", 64) and
         af == String.duplicate("b", 64) do
      {:ok,
       %{
         @receipt_id => %{
           author_id: author,
           ticket: "WELL-607",
           version: 1,
           candidate_digest: candidate_digest,
           packet_digest: packet_digest,
           method_id: "fictional_package",
           method_version: 1,
           method_digest: method_digest,
           locale_digests: locales
         }
       }}
    else
      :error
    end
  end

  defp source_registration(_), do: :error

  defp recipient_receipt(
         %{
           "recipient_id" => recipient,
           "purchase_id" => purchase,
           "payment_id" => payment,
           "right_id" => right,
           "author_id" => author,
           "binding" => binding,
           "method_pin" => pin,
           "locale" => locale,
           "source_digest" => source_digest
         } = fields
       )
       when map_size(fields) == 9 and locale in ["en", "af"] do
    with true <- Enum.all?([recipient, purchase, payment, right, author], &uuid?/1),
         true <- digest?(source_digest),
         {:ok, binding} <- decode_binding(binding),
         {:ok, pin} <- method_pin(pin) do
      {:ok,
       %{
         recipient_id: recipient,
         purchase_id: purchase,
         payment_id: payment,
         right_id: right,
         author_id: author,
         binding: binding,
         method_pin: pin,
         locale: locale,
         source_digest: source_digest
       }}
    else
      _ -> :error
    end
  end

  defp recipient_receipt(_), do: :error

  defp decode_binding(
         %{"id" => id, "version" => 1, "digest" => digest, "reviews" => reviews} = fields
       )
       when map_size(fields) == 4 and is_map(reviews) and map_size(reviews) == 5 do
    if uuid?(id) and digest?(digest) and
         Enum.all?(~w(methodology content en af editorial), &uuid?(Map.get(reviews, &1))) do
      {:ok, %{id: id, version: 1, digest: digest, reviews: reviews}}
    else
      :error
    end
  end

  defp decode_binding(_), do: :error

  defp method_pin(%{"id" => "fictional_package", "version" => 1, "digest" => digest} = fields)
       when map_size(fields) == 3 do
    if digest?(digest),
      do: {:ok, %{id: "fictional_package", version: 1, digest: digest}},
      else: :error
  end

  defp method_pin(_), do: :error

  defp matching_source(
         %{
           @receipt_id => %{
             author_id: author,
             candidate_digest: candidate_digest,
             method_digest: method_digest,
             locale_digests: locales
           }
         },
         %{
           author_id: author,
           binding: %{digest: candidate_digest},
           method_pin: %{digest: method_digest},
           locale: locale,
           source_digest: source_digest
         }
       ) do
    if locales[locale] == source_digest, do: :ok, else: :error
  end

  defp matching_source(_, _), do: :error

  # Reconstruct only the known public-fictional package, never arbitrary DB
  # records or private source text as authority. The trusted parent registered
  # exactly this source and recipient, and actual owner locks recheck live state.
  def install(%{cut: cut, source: source, recipient: recipient, key: key}) do
    {subject, _} = ExternalAssessmentFixtures.external_fixture(2)
    ExternalAssessmentFixtures.register(subject, recipient.author_id)

    with true <- Application.fetch_env!(:new_you, @source) === source,
         {:ok, digest} <- CandidatePackage.validate_application(subject, recipient.author_id),
         true <- digest === recipient.binding.digest,
         {:ok, %{method: method, method_pin: pin}} <-
           CandidatePackage.scoring_method(subject, recipient.author_id),
         true <- pin === recipient.method_pin,
         true <- method.locale_digests[recipient.locale] === recipient.source_digest do
      Application.put_env(:new_you, :identity_token_signing_secret, key)

      if cut == "deny_source", do: Application.delete_env(:new_you, @source)

      if cut == "deny_recipient" do
        Application.delete_env(:new_you, @recipient)
      else
        Application.put_env(:new_you, @recipient, %{recipient.recipient_id => recipient})
      end

      :ok
    else
      _ -> :error
    end
  end

  defp uuid?(value),
    do: is_binary(value) and byte_size(value) == 36 and Ecto.UUID.cast(value) == {:ok, value}

  defp digest?(value),
    do: is_binary(value) and byte_size(value) == 64 and Regex.match?(~r/\A[0-9a-f]{64}\z/, value)
end

alias NewYou.{Repo, Temperament}
alias NewYou.Proof.Well618ExternalReportRestart
alias NewYou.Temperament.{AssessmentReport, Attempt}
alias Ecto.Adapters.SQL.Sandbox
require Ash.Query

:test = Mix.env()
:ok = Sandbox.checkout(Repo, sandbox: false)

outcome =
  try do
    input =
      case Well618ExternalReportRestart.input(IO.gets("")) do
        {:ok, value} -> value
        _ -> raise "invalid external TEST restart input"
      end

    case Well618ExternalReportRestart.install(input) do
      :ok -> :ok
      _ -> raise "invalid external TEST registry"
    end

    %{id: id, cut: cut, credentials: credentials} = input
    IO.puts("P815_STARTED")

    recover = fn ->
      report_id =
        case Temperament.recover_external_report(credentials, id) do
          {:ok, %{state: :report_prepared, id: ^id, report_ref: report_id}} -> report_id
          _ -> raise "external TEST report recovery unavailable"
        end

      # Verify actual persisted report on this fresh connection without its
      # content, identifiers, source or credentials in child output.
      true =
        match?(
          {:ok, [%AssessmentReport{id: ^report_id}]},
          AssessmentReport
          |> Ash.Query.filter(id == ^report_id)
          |> Ash.read(authorize?: false)
        )
    end

    interrupt = fn ->
      IO.puts("P815_CHECKPOINT")
      IO.puts("P815_INTERRUPT_READY")
      Process.sleep(:infinity)
    end

    IO.puts("P815_OPERATION")

    case cut do
      "before" ->
        Ash.transact(Attempt, fn ->
          recover.()
          interrupt.()
        end)

      "after" ->
        recover.()
        interrupt.()

      "retry" ->
        recover.()
        IO.puts("S1_COMPLETED")

      _ ->
        true =
          match?(
            {:error, :unavailable},
            Temperament.recover_external_report(credentials, id)
          )

        IO.puts("S1_COMPLETED")
    end

    :ok
  rescue
    _ -> :error
  after
    Sandbox.checkin(Repo)
  end

# Keep child diagnostics fixed and bounded, never re-raise original exception
# arguments which can contain the private fixture authentication input.
if outcome == :error, do: raise("external TEST report restart proof failed")
