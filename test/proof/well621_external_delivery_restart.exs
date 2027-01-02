defmodule NewYou.Proof.Well621ExternalDeliveryRestart do
  @moduledoc false

  alias NewYou.{Repo, Temperament, ExternalAssessmentFixtures}
  alias NewYou.Proof.PlanPaymentObservation
  alias NewYou.Entitlements.PlanRight
  alias NewYou.Temperament.{AssessmentAvailability, AssessmentDeliveryHistory, Attempt}
  alias Ecto.Adapters.SQL.Sandbox

  @denied {:error, :unavailable}
  @uuid_fields ~w(recipient_id purchase_id payment_id right_id claim_id attempt_id result_id report_id operation_id candidate_id interpretation_id)a
  @digest_fields ~w(source_digest method_digest interpretation_digest language_digest candidate_digest)a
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
            "id" => id,
            "cut" => cut,
            "credentials" => credentials,
            "fixture_key" => encoded,
            "source_registration" => source,
            "recipient_receipt" => recipient,
            "operation" => operation,
            "delivery_ref" => delivery,
            "authority" => signed
          } = fields} <- Jason.decode(raw),
         true <- map_size(fields) == 9 and uuid?(id) and uuid?(operation) and cut in @cuts,
         true <- valid_delivery_ref?(cut, delivery),
         {:ok, auth} <- credentials(credentials),
         true <- is_binary(encoded) and byte_size(encoded) == 44,
         {:ok, key} when byte_size(key) == 32 <- Base.decode64(encoded),
         {:ok, source} <- source_registration(source),
         {:ok, recipient} <- recipient_receipt(recipient),
         :ok <- matching_source(source, recipient),
         {:ok, authority} <- decode_proof(signed, recipient, id, operation) do
      {:ok,
       %{
         id: id,
         cut: cut,
         credentials: auth,
         key: key,
         source: source,
         recipient: recipient,
         operation: operation,
         delivery: delivery,
         authority: authority
       }}
    else
      _ -> :error
    end
  end

  def input(_), do: :error

  defp valid_delivery_ref?(cut, nil), do: cut in ["before", "after", "recover"]

  defp valid_delivery_ref?(cut, id),
    do: cut in ["retry", "deny_source", "deny_recipient", "deny_current"] and uuid?(id)

  defp decode_proof(
         %{"fields" => fields, "signature" => encoded} = outer,
         recipient,
         id,
         operation
       )
       when map_size(outer) == 2 and is_map(fields) and map_size(fields) == 24 do
    expected = @uuid_fields ++ @digest_fields

    with true <- fields["scope"] == "assessment_external_native_delivery_initial",
         true <- fields["retention_class"] == "synthetic_minimum_history",
         true <- Enum.all?(@uuid_fields, &uuid?(fields[Atom.to_string(&1)])),
         true <- Enum.all?(@digest_fields, &digest?(fields[Atom.to_string(&1)])),
         true <- proof_matches?(fields, recipient, id, operation),
         true <- is_binary(encoded) and byte_size(encoded) == 44,
         {:ok, <<_::256>> = signature} <- Base.decode64(encoded),
         known <- Map.new(expected, &{&1, fields[Atom.to_string(&1)]}),
         exact <-
           Map.merge(known, %{
             scope: :assessment_external_native_delivery_initial,
             retention_class: :synthetic_minimum_history,
             candidate_version: 1,
             candidate_reviews: recipient.binding.reviews,
             method_id: "fictional_package",
             method_version: 1,
             locale: recipient.locale,
             language_version: recipient.locale <> "-interpretation-1"
           }),
         authority <- %PlanPaymentObservation{fields: exact, signature: signature},
         {:ok, ^exact} <- PlanPaymentObservation.verify(authority) do
      {:ok, authority}
    else
      _ -> :error
    end
  end

  defp decode_proof(_, _, _, _), do: :error

  defp proof_matches?(fields, recipient, id, operation) do
    expected = %{
      "recipient_id" => recipient.recipient_id,
      "purchase_id" => recipient.purchase_id,
      "payment_id" => recipient.payment_id,
      "right_id" => recipient.right_id,
      "attempt_id" => id,
      "operation_id" => operation,
      "candidate_id" => recipient.binding.id,
      "candidate_version" => 1,
      "candidate_digest" => recipient.binding.digest,
      "candidate_reviews" => recipient.binding.reviews,
      "method_id" => "fictional_package",
      "method_version" => 1,
      "method_digest" => recipient.method_pin.digest,
      "locale" => recipient.locale,
      "source_digest" => recipient.source_digest,
      "language_version" => recipient.locale <> "-interpretation-1"
    }

    Map.take(fields, Map.keys(expected)) === expected
  end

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
      ack = deliver(request)
      # The actual owner writes exist in this connection, but an
      # enclosing transaction can still abort. No read projection.
      @denied = Temperament.read_external_delivered_report(request.credentials, ack.delivery_ref)
      interrupt()
    end)
  end

  defp execute_cut(%{cut: "after"} = request) do
    deliver(request)
    interrupt()
  end

  defp execute_cut(%{cut: cut} = request) when cut in ["recover", "retry"] do
    ack = deliver(request)
    true = cut == "recover" or ack.delivery_ref == request.delivery

    {:ok,
     %{
       state: :available,
       delivery_ref: id,
       report_ref: report_id,
       successful_at: at,
       sections: sections
     }} = Temperament.read_external_delivered_report(request.credentials, ack.delivery_ref)

    true =
      id == ack.delivery_ref and at == ack.successful_at and
        report_id == request.authority.fields.report_id and map_size(sections) == 12

    IO.puts("S1_COMPLETED")
  end

  defp execute_cut(%{cut: cut} = request)
       when cut in ["deny_source", "deny_recipient", "deny_current"] do
    @denied =
      Temperament.deliver_external_report(
        request.credentials,
        request.id,
        request.operation,
        request.authority
      )

    @denied = Temperament.read_external_delivered_report(request.credentials, request.delivery)
    IO.puts("S1_COMPLETED")
  end

  defp deliver(request) do
    {:ok,
     %{
       state: :delivered,
       id: id,
       operation_id: operation,
       delivery_ref: delivery,
       successful_at: at
     } = ack} =
      Temperament.deliver_external_report(
        request.credentials,
        request.id,
        request.operation,
        request.authority
      )

    true = id == request.id and operation == request.operation

    %{state: :delivered, delivery_id: ^delivery, claim_id: claim} =
      Ash.get!(Attempt, id, authorize?: false)

    right = Ash.get!(PlanRight, request.authority.fields.right_id, authorize?: false)

    %{state: :consumed, consumed_delivery_id: ^delivery, consumed_at: ^at, claim_id: ^claim} =
      right

    %{id: ^delivery, attempt_id: ^id, successful_at: ^at, claim_id: ^claim} =
      Ash.get!(AssessmentAvailability, delivery, authorize?: false)

    %{
      id: ^delivery,
      successful_at: ^at,
      claim_id: ^claim,
      retention_class: :synthetic_minimum_history
    } =
      Ash.get!(AssessmentDeliveryHistory, delivery, authorize?: false)

    ack
  end

  defp interrupt do
    IO.puts("P815_CHECKPOINT")
    IO.puts("P815_INTERRUPT_READY")
    Process.sleep(:infinity)
  end
end

:test = Mix.env()

try do
  {:ok, request} = NewYou.Proof.Well621ExternalDeliveryRestart.input(IO.gets(""))
  NewYou.Proof.Well621ExternalDeliveryRestart.execute(request)
rescue
  _ ->
    IO.puts("WELL621_PHYSICAL_FAILED")
    System.halt(1)
catch
  _, _ ->
    IO.puts("WELL621_PHYSICAL_FAILED")
    System.halt(1)
end
