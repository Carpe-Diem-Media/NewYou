defmodule NewYou.Proof.Well637ExternalDisputedRestart do
  @moduledoc false

  alias NewYou.{ExternalAssessmentFixtures, Repo, Temperament}
  alias NewYou.Entitlements.PlanRight
  alias NewYou.Proof.PlanPaymentObservation
  alias NewYou.Temperament.Attempt
  alias Ecto.Adapters.SQL.Sandbox
  alias NewYou.Temperament.CandidatePackage

  @source :external_assessment_source_receipts
  @recipient :external_assessment_participant_receipts
  @receipt_id "fictional_source_receipt"
  @cuts ~w(before after recover retry deny_source deny_recipient deny_current)
  @max_input 16_384

  # This standalone TEST child receives only the trusted parent fixture's one
  # bounded JSON line. No arbitrary term/atom decoding or real source text.
  def input(raw) when is_binary(raw) and byte_size(raw) <= @max_input do
    with {:ok,
          %{
            "cut" => cut,
            "fixture_key" => encoded,
            "source_registration" => source,
            "recipient_receipt" => raw_recipient,
            "authority" => signed
          } = fields} <- Jason.decode(raw),
         true <- map_size(fields) == 5 and cut in @cuts,
         true <- is_binary(encoded) and byte_size(encoded) == 44,
         {:ok, key} when byte_size(key) == 32 <- Base.decode64(encoded),
         {:ok, source} <- source_registration(source),
         {:ok, recipient} <- recipient_receipt(raw_recipient),
         :ok <- matching_source(source, recipient),
         {:ok, authority} <- decode_proof(signed, raw_recipient, recipient) do
      {:ok, %{cut: cut, key: key, source: source, recipient: recipient, authority: authority}}
    else
      _ -> :error
    end
  end

  def input(_), do: :error

  defp decode_proof(
         %{
           "fields" =>
             %{
               "scope" => "external_assessment_disputed_technical_failure",
               "failure_operation" => "external_progress_unavailable",
               "attempt_id" => id,
               "claim_id" => claim,
               "attempt_operation_id" => operation,
               "revision" => revision,
               "deadline_us" => deadline,
               "recipient_receipt" => raw_recipient,
               "dispute_case_id" => case_id,
               "dispute_receipt_id" => receipt_id,
               "reconcile_version" => 1,
               "effect_version" => 1
             } = fields,
           "signature" => encoded
         } = outer,
         raw_recipient,
         recipient
       )
       when map_size(outer) == 2 and map_size(fields) == 12 and is_integer(revision) and
              revision in 1..2_147_483_647 and is_integer(deadline) and
              deadline in 0..253_402_300_799_999_999 do
    with true <- Enum.all?([id, claim, operation, case_id, receipt_id], &uuid?/1),
         true <- is_binary(encoded) and byte_size(encoded) == 44,
         {:ok, <<_::256>> = signature} <- Base.decode64(encoded),
         exact <- %{
           scope: :external_assessment_disputed_technical_failure,
           failure_operation: :external_progress_unavailable,
           attempt_id: id,
           claim_id: claim,
           attempt_operation_id: operation,
           revision: revision,
           deadline_us: deadline,
           recipient_receipt: recipient,
           dispute_case_id: case_id,
           dispute_receipt_id: receipt_id,
           reconcile_version: 1,
           effect_version: 1
         },
         authority <- %PlanPaymentObservation{fields: exact, signature: signature},
         {:ok, ^exact} <- PlanPaymentObservation.verify(authority) do
      {:ok, authority}
    else
      _ -> :error
    end
  end

  defp decode_proof(_, _, _), do: :error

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

  def execute(request) do
    :ok = Sandbox.checkout(Repo, sandbox: false)

    try do
      :ok = install(request)
      IO.puts("P815_STARTED")
      IO.puts("P815_OPERATION")
      execute_cut(request)
    after
      Sandbox.checkin(Repo)
    end
  end

  defp execute_cut(%{cut: "before"} = request) do
    Ash.transact(Attempt, fn ->
      preserve(request)
      interrupt()
    end)
  end

  defp execute_cut(%{cut: "after"} = request) do
    preserve(request)
    interrupt()
  end

  defp execute_cut(%{cut: "recover"} = request) do
    preserve(request)
    IO.puts("S1_COMPLETED")
  end

  defp execute_cut(%{cut: "retry", authority: authority} = request) do
    # The private fixture fixes the existing owner's TEST clock one
    # microsecond beyond the original deadline; no production clock override.
    late = DateTime.from_unix!(authority.fields.deadline_us + 1, :microsecond)
    Process.put({NewYou.Temperament.Attempts, :clock}, late)
    preserve(request)
    IO.puts("S1_COMPLETED")
  end

  defp execute_cut(%{cut: cut} = request)
       when cut in ["deny_source", "deny_recipient", "deny_current"] do
    {:error, :unavailable} = Temperament.preserve_external_disputed_attempt(request.authority)
    IO.puts("S1_COMPLETED")
  end

  defp preserve(%{authority: authority, recipient: recipient}) do
    {:ok, %{state: :recovery_required}} =
      Temperament.preserve_external_disputed_attempt(authority)

    %{attempt_id: id, claim_id: claim, revision: revision, deadline_us: deadline} =
      authority.fields

    %{
      state: :active,
      recovery_required: true,
      accepted_at: nil,
      claim_id: ^claim,
      revision: ^revision,
      deadline: at
    } = Ash.get!(Attempt, id, authorize?: false)

    true = DateTime.to_unix(at, :microsecond) == deadline

    %{state: :suspended, claim_id: ^claim, consumed_delivery_id: nil, consumed_at: nil} =
      Ash.get!(PlanRight, recipient.right_id, authorize?: false)

    %{dispute_case_id: case_id, dispute_receipt_id: receipt_id} = authority.fields

    %{
      state: :contested,
      qualified_effect: :suspend,
      last_receipt_id: ^receipt_id,
      reconcile_version: 1,
      effect_version: 1,
      acknowledged_version: 1
    } =
      Ash.get!(NewYou.Commerce.PaystackDisputeCase, case_id, authorize?: false)

    %{state: :qualified, applied_version: 1} =
      Ash.get!(NewYou.Commerce.PaystackDisputeReceipt, receipt_id, authorize?: false)

    :ok
  end

  defp interrupt do
    IO.puts("P815_CHECKPOINT")
    IO.puts("P815_INTERRUPT_READY")
    Process.sleep(:infinity)
  end
end

:test = Mix.env()

try do
  {:ok, request} = NewYou.Proof.Well637ExternalDisputedRestart.input(IO.gets(""))
  NewYou.Proof.Well637ExternalDisputedRestart.execute(request)
rescue
  _ ->
    IO.puts("WELL637_PHYSICAL_FAILED")
    System.halt(1)
catch
  _, _ ->
    IO.puts("WELL637_PHYSICAL_FAILED")
    System.halt(1)
end
