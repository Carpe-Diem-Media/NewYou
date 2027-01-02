defmodule NewYou.Proof.Well617DeliveryRestart do
  @moduledoc false
  alias NewYou.{Repo, Temperament}
  alias NewYou.Entitlements.PlanRight
  alias NewYou.Proof.PlanPaymentObservation
  alias NewYou.Temperament.{AssessmentAvailability, AssessmentDeliveryHistory, Attempt}
  alias Ecto.Adapters.SQL.Sandbox

  @uuid_fields ~w(recipient_id purchase_id right_id claim_id attempt_id result_id report_id operation_id)a
  @digest_fields ~w(source_digest method_digest interpretation_digest language_digest)a
  @denied {:error, :unavailable}

  def input(data) when is_binary(data) and byte_size(data) <= 16_384 do
    with {:ok,
          %{
            "id" => id,
            "operation" => operation,
            "cut" => cut,
            "credentials" => %{"session_id" => session, "token" => token} = auth,
            "fixture_key" => encoded_key,
            "authority" => outer_proof,
            "delivery_ref" => delivery
          } = value} <- Jason.decode(data),
         true <- map_size(value) == 7 and map_size(auth) == 2,
         true <- cut in ["before", "after", "recover", "retry", "denied"],
         true <- Enum.all?([id, operation, session], &uuid?/1),
         true <- is_binary(token) and byte_size(token) in 1..4096,
         true <- is_nil(delivery) or uuid?(delivery),
         true <-
           (cut in ["before", "after", "recover"] and is_nil(delivery)) or
             (cut in ["retry", "denied"] and uuid?(delivery)),
         {:ok, key} <- decode32(encoded_key),
         {:ok, authority} <- decode_proof(outer_proof),
         true <- authority.fields.attempt_id == id and authority.fields.operation_id == operation do
      {:ok,
       %{
         id: id,
         operation: operation,
         cut: cut,
         key: key,
         credentials: %{session_id: session, token: token},
         authority: authority,
         delivery: delivery
       }}
    else
      _ -> @denied
    end
  end

  def input(_), do: @denied

  defp decode_proof(%{"fields" => fields, "signature" => encoded} = outer)
       when map_size(outer) == 2 and is_map(fields) and map_size(fields) == 14 do
    expected = @uuid_fields ++ @digest_fields

    with true <-
           fields["scope"] == "assessment_native_delivery_initial" and
             fields["retention_class"] == "synthetic_minimum_history",
         true <- Enum.all?(@uuid_fields, &uuid?(fields[Atom.to_string(&1)])),
         true <- Enum.all?(@digest_fields, &digest?(fields[Atom.to_string(&1)])),
         {:ok, signature} <- decode32(encoded),
         known <- Map.new(expected, &{&1, fields[Atom.to_string(&1)]}),
         exact <-
           Map.merge(known, %{
             scope: :assessment_native_delivery_initial,
             retention_class: :synthetic_minimum_history
           }),
         authority <- %PlanPaymentObservation{fields: exact, signature: signature},
         {:ok, ^exact} <- PlanPaymentObservation.verify(authority) do
      {:ok, authority}
    else
      _ -> @denied
    end
  end

  defp decode_proof(_), do: @denied

  defp decode32(value) when is_binary(value) and byte_size(value) == 44 do
    case Base.decode64(value) do
      {:ok, <<_::256>> = decoded} -> {:ok, decoded}
      _ -> @denied
    end
  end

  defp decode32(_), do: @denied

  defp uuid?(value),
    do: is_binary(value) and byte_size(value) == 36 and Ecto.UUID.cast(value) == {:ok, value}

  defp digest?(value),
    do: is_binary(value) and byte_size(value) == 64 and Regex.match?(~r/\A[0-9a-f]{64}\z/, value)

  def execute(request) do
    :ok = Sandbox.checkout(Repo, sandbox: false)

    try do
      Application.put_env(:new_you, :identity_token_signing_secret, request.key)
      IO.puts("P815_STARTED")
      IO.puts("P815_OPERATION")

      case request.cut do
        "before" ->
          Ash.transact(Attempt, fn ->
            ack = deliver(request)
            # The actual owner writes exist in this connection, but an
            # enclosing transaction can still abort. No read projection.
            @denied = Temperament.read_delivered_report(request.credentials, ack.delivery_ref)
            interrupt()
          end)

        "after" ->
          deliver(request)
          interrupt()

        cut when cut in ["recover", "retry"] ->
          ack = deliver(request)
          true = cut == "recover" or ack.delivery_ref == request.delivery

          {:ok,
           %{
             state: :available,
             delivery_ref: id,
             report_ref: report_id,
             successful_at: at,
             sections: sections
           }} =
            Temperament.read_delivered_report(request.credentials, ack.delivery_ref)

          true =
            id == ack.delivery_ref and at == ack.successful_at and
              report_id == request.authority.fields.report_id and map_size(sections) == 12

          IO.puts("S1_COMPLETED")

        "denied" ->
          @denied =
            Temperament.deliver_report(
              request.credentials,
              request.id,
              request.operation,
              request.authority
            )

          @denied = Temperament.read_delivered_report(request.credentials, request.delivery)
          IO.puts("S1_COMPLETED")
      end
    after
      Sandbox.checkin(Repo)
    end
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
      Temperament.deliver_report(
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
  {:ok, request} = NewYou.Proof.Well617DeliveryRestart.input(IO.gets(""))
  NewYou.Proof.Well617DeliveryRestart.execute(request)
rescue
  _ ->
    IO.puts("WELL617_PHYSICAL_FAILED")
    System.halt(1)
catch
  _, _ ->
    IO.puts("WELL617_PHYSICAL_FAILED")
    System.halt(1)
end
