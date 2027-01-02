if Mix.env() == :test do
  defmodule NewYou.Temperament.ExternalAssessmentParticipant do
    @moduledoc """
    Isolated TEST-only recipient receipt for an explicitly controlled external
    assessment journey. A trusted fixture registers the exact synthetic
    recipient, original purchase, payment and Assessment right, approved
    candidate/review binding, method pin and locale source digest before the
    dedicated owner call. It is not supplied by the session/request or a
    generic publisher setting.

    This receipt adds no rights, purpose, current source approval or Identity
    authority. The owning attempt transaction independently verifies each of
    those. The registry remains fixed during a fixture; no durable runtime
    revocation or public route is introduced.
    """

    alias NewYou.Temperament.CandidatePackage
    @registry :external_assessment_participant_receipts
    @denied {:error, :unavailable}

    @doc "Derive the exact external start request from the trusted receipt, never caller package fields."
    @spec request(term(), term(), term()) :: {:ok, map()} | {:error, :unavailable}
    def request(recipient, purchase, locale) do
      with {:ok, entry} <- receipt(recipient),
           true <- entry.purchase_id === purchase and entry.locale === locale do
        {:ok,
         %{
           purchase_id: purchase,
           author_id: entry.author_id,
           locale: locale,
           binding: entry.binding
         }}
      else
        _ -> @denied
      end
    end

    @doc """
    Resolve only the minimal original reference for the fixed TEST journey.
    This is discovery, not current owner authority or report access.
    """
    def journey_reference(recipient, locale) do
      case receipt(recipient) do
        {:ok, %{locale: ^locale} = entry} ->
          {:ok, Map.take(entry, [:recipient_id, :purchase_id, :right_id, :binding])}

        _ ->
          @denied
      end
    end

    @doc """
    Match the actual owning right and published candidate to the exact local
    recipient receipt. The caller must hold original purchase and publication
    authority locks and recheck Identity/Privacy before any effect.
    """
    @spec allowed?(term(), term(), term(), term()) :: boolean()
    def allowed?(candidate, binding, %{state: :held_unconsumed} = right, locale),
      do: matching_receipt?(candidate, binding, right, locale)

    def allowed?(_, _, _, _), do: false

    @doc """
    Distinct dedicated delivery-only receipt guard. An accepted active row
    requires its original held claim. Only an actually delivered row whose
    exact right retains the same consumption marker and claim may qualify
    historical delivery acknowledgement/read. Ordinary start/save/submit/
    preparation continue to require held-unconsumed in allowed?/4.
    """
    @spec delivery_allowed?(term(), term(), term(), term()) :: boolean()
    def delivery_allowed?(
          candidate,
          binding,
          %{claim_id: claim, locale: locale} = row,
          %{claim_id: claim} = right
        ) do
      same_attempt_right?(row, right) and is_binary(claim) and
        delivery_state?(row, right) and matching_receipt?(candidate, binding, right, locale)
    end

    def delivery_allowed?(_, _, _, _), do: false

    defp delivery_state?(
           %{state: :active, accepted_at: %DateTime{}, delivery_id: nil},
           %{state: :held_unconsumed, consumed_delivery_id: nil}
         ),
         do: true

    defp delivery_state?(
           %{state: :delivered, accepted_at: %DateTime{}, delivery_id: delivered},
           %{state: :consumed, consumed_delivery_id: delivered, consumed_at: %DateTime{}}
         )
         when is_binary(delivered), do: true

    defp delivery_state?(_, _), do: false

    defp matching_receipt?(
           %{id: id, author_id: author, version: version, digest: digest, subject: subject},
           %{id: id, version: version, digest: digest} = binding,
           %{
             id: right,
             recipient_id: recipient,
             purchase_id: purchase,
             payment_id: payment,
             component: :assessment
           },
           locale
         ) do
      with {:ok, entry} <- receipt(recipient),
           true <-
             entry.right_id === right and entry.purchase_id === purchase and
               entry.payment_id === payment and entry.author_id === author,
           true <- entry.binding === binding and entry.locale === locale,
           %{"source" => "external-test-v1"} <- subject,
           {:ok, ^digest} <- CandidatePackage.validate_application(subject, author),
           {:ok, %{method: method, method_pin: pin}} <-
             CandidatePackage.scoring_method(subject, author) do
        entry.method_pin === pin and entry.source_digest === method.locale_digests[locale]
      else
        _ -> false
      end
    end

    defp matching_receipt?(_, _, _, _), do: false

    @doc """
    Verify the explicit synthetic TEST warning fixture proof only for its exact
    current registered recipient/source. All fields are bounded before HMAC;
    the owning warning transaction must still match the actual attempt, right,
    claim, publication, Identity, Privacy and current due interval.
    """
    @spec warning_authority(term()) :: {:ok, map()} | {:error, :unavailable}
    def warning_authority(
          %NewYou.Proof.PlanPaymentObservation{
            fields:
              %{
                scope: :external_assessment_warning,
                attempt_id: id,
                claim_id: claim,
                warning_at_us: warning,
                deadline_us: deadline,
                recipient_receipt: %{recipient_id: recipient} = entry
              } = fields
          } = evidence
        )
        when map_size(fields) == 6 do
      with true <- valid_warning_times?(warning, deadline),
           true <- uuid?(id) and (is_nil(claim) or uuid?(claim)),
           true <- valid?(entry, recipient),
           {:ok, ^entry} <- receipt(recipient),
           {:ok, ^fields} <- NewYou.Proof.PlanPaymentObservation.verify(evidence) do
        {:ok, fields}
      else
        _ -> @denied
      end
    end

    def warning_authority(_), do: @denied

    defp valid_warning_times?(warning, deadline)
         when is_integer(warning) and is_integer(deadline) and
                warning >= 0 and warning <= 253_402_300_799_999_999 and
                deadline >= 0 and deadline <= 253_402_300_799_999_999 and
                deadline - warning == 172_800_000_000,
         do: true

    defp valid_warning_times?(_, _), do: false

    @doc "Match a verified warning proof to the actual locked original attempt and right."
    @spec warning_matches?(term(), term(), term(), term()) :: boolean()
    def warning_matches?(
          %{
            attempt_id: id,
            claim_id: claim,
            warning_at_us: warning,
            deadline_us: deadline,
            recipient_receipt: %{
              recipient_id: recipient,
              purchase_id: purchase,
              payment_id: payment,
              right_id: credit,
              author_id: author,
              binding: binding,
              locale: locale
            }
          },
          %{
            id: id,
            claim_id: claim,
            recipient_id: recipient,
            purchase_id: purchase,
            right_id: credit,
            author_id: author,
            candidate_id: candidate,
            locale: locale,
            warning_at: %DateTime{} = warning_at,
            deadline: %DateTime{} = deadline_at
          },
          %{id: candidate} = binding,
          %{
            id: credit,
            recipient_id: recipient,
            purchase_id: purchase,
            payment_id: payment,
            claim_id: claim
          }
        ) do
      DateTime.to_unix(warning_at, :microsecond) == warning and
        DateTime.to_unix(deadline_at, :microsecond) == deadline
    end

    def warning_matches?(_, _, _, _), do: false

    @doc "Verify a bounded, exact synthetic technical-failure certificate; no participant flag."
    @spec technical_authority(term()) :: {:ok, map()} | {:error, :unavailable}
    def technical_authority(
          %NewYou.Proof.PlanPaymentObservation{
            fields:
              %{
                scope: :external_assessment_technical_failure,
                failure_operation: :external_progress_unavailable,
                attempt_id: id,
                claim_id: claim,
                attempt_operation_id: operation,
                revision: revision,
                deadline_us: deadline,
                recipient_receipt: %{recipient_id: recipient} = entry
              } = fields
          } = evidence
        )
        when map_size(fields) == 8 do
      with true <- valid_technical_pin?(id, claim, operation, revision, deadline),
           true <- valid?(entry, recipient),
           {:ok, ^entry} <- receipt(recipient),
           {:ok, ^fields} <- NewYou.Proof.PlanPaymentObservation.verify(evidence) do
        {:ok, fields}
      else
        _ -> @denied
      end
    end

    def technical_authority(_), do: @denied

    defp valid_technical_pin?(id, claim, operation, revision, deadline)
         when is_integer(revision) and revision in 1..2_147_483_647 and
                is_integer(deadline) and deadline in 0..253_402_300_799_999_999,
         do: Enum.all?([id, claim, operation], &uuid?/1)

    defp valid_technical_pin?(_, _, _, _, _), do: false

    @doc "Match the exact saved claim/operation/revision/deadline and live external source."
    @spec technical_matches?(term(), term(), term(), term()) :: boolean()
    def technical_matches?(fields, row, binding, %{state: :held_unconsumed} = right),
      do: technical_tuple_matches?(fields, row, binding, right)

    def technical_matches?(_, _, _, _), do: false

    @doc "Separate suspended-only exact original technical custody matcher."
    def disputed_technical_matches?(
          fields,
          row,
          binding,
          %{state: :suspended, consumed_at: nil} = right
        ),
        do: technical_tuple_matches?(fields, row, binding, right)

    def disputed_technical_matches?(_, _, _, _), do: false

    defp technical_tuple_matches?(
           %{
             attempt_id: id,
             claim_id: claim,
             attempt_operation_id: operation,
             revision: revision,
             deadline_us: deadline,
             recipient_receipt: %{
               recipient_id: recipient,
               purchase_id: purchase,
               payment_id: payment,
               right_id: credit,
               author_id: author,
               binding: binding,
               locale: locale
             }
           },
           %{
             id: id,
             claim_id: claim,
             operation_id: operation,
             revision: revision,
             recipient_id: recipient,
             purchase_id: purchase,
             right_id: credit,
             author_id: author,
             candidate_id: candidate,
             locale: locale,
             state: :active,
             accepted_at: nil,
             delivery_id: nil,
             started_scoring_at: %DateTime{},
             deadline: %DateTime{} = deadline_at,
             answers: answers
           },
           %{id: candidate} = binding,
           %{
             id: credit,
             recipient_id: recipient,
             purchase_id: purchase,
             payment_id: payment,
             claim_id: claim,
             consumed_delivery_id: nil
           }
         )
         when is_binary(claim) and is_map(answers) and map_size(answers) > 0,
         do: DateTime.to_unix(deadline_at, :microsecond) == deadline

    defp technical_tuple_matches?(_, _, _, _), do: false

    @doc "Verify only the distinct bounded signed technical custody evidence for one exact owed refund."
    @spec owed_technical_authority(term()) :: {:ok, map()} | {:error, :unavailable}
    def owed_technical_authority(
          %NewYou.Proof.PlanPaymentObservation{
            fields:
              %{
                scope: :external_assessment_owed_technical_failure,
                failure_operation: :external_progress_unavailable,
                attempt_id: id,
                claim_id: claim,
                attempt_operation_id: operation,
                revision: revision,
                deadline_us: deadline,
                recipient_receipt: %{recipient_id: recipient} = entry,
                refund_id: refund
              } = fields
          } = evidence
        )
        when map_size(fields) == 9 do
      with true <- valid_technical_pin?(id, claim, operation, revision, deadline),
           true <- uuid?(refund),
           true <- valid?(entry, recipient),
           {:ok, ^entry} <- receipt(recipient),
           {:ok, ^fields} <- NewYou.Proof.PlanPaymentObservation.verify(evidence) do
        {:ok, fields}
      else
        _ -> @denied
      end
    end

    def owed_technical_authority(_), do: @denied

    @doc "Verify distinct bounded synthetic custody evidence pinned to the sole initial acknowledged contested dispute."
    @spec disputed_technical_authority(term()) :: {:ok, map()} | {:error, :unavailable}
    def disputed_technical_authority(
          %NewYou.Proof.PlanPaymentObservation{
            fields:
              %{
                scope: :external_assessment_disputed_technical_failure,
                failure_operation: :external_progress_unavailable,
                attempt_id: id,
                claim_id: claim,
                attempt_operation_id: operation,
                revision: revision,
                deadline_us: deadline,
                recipient_receipt: %{recipient_id: recipient} = entry,
                dispute_case_id: case_id,
                dispute_receipt_id: receipt_id,
                reconcile_version: 1,
                effect_version: 1
              } = fields
          } = evidence
        )
        when map_size(fields) == 12 do
      with true <- valid_technical_pin?(id, claim, operation, revision, deadline),
           true <- uuid?(case_id) and uuid?(receipt_id),
           true <- valid?(entry, recipient),
           {:ok, ^entry} <- receipt(recipient),
           {:ok, ^fields} <- NewYou.Proof.PlanPaymentObservation.verify(evidence) do
        {:ok, fields}
      else
        _ -> @denied
      end
    end

    def disputed_technical_authority(_), do: @denied

    @doc "Separate suspended original source pin: no ordinary exercise or delivery eligibility."
    def disputed_custody_allowed?(
          candidate,
          binding,
          %{
            state: :active,
            accepted_at: nil,
            delivery_id: nil,
            claim_id: claim,
            locale: locale,
            started_scoring_at: %DateTime{},
            answers: answers
          } = row,
          %{state: :suspended, claim_id: claim, consumed_delivery_id: nil, consumed_at: nil} =
            right
        )
        when is_binary(claim) and is_map(answers) and map_size(answers) > 0 do
      same_attempt_right?(row, right) and matching_receipt?(candidate, binding, right, locale)
    end

    def disputed_custody_allowed?(_, _, _, _), do: false

    @doc "Verify the exact bounded signed local terminal-reconciliation worker fixture."
    @spec terminal_authority(term()) :: {:ok, map()} | {:error, :unavailable}
    def terminal_authority(
          %NewYou.Proof.PlanPaymentObservation{
            fields:
              %{
                scope: :external_assessment_terminal_reconciliation,
                attempt_id: id,
                claim_id: claim,
                attempt_operation_id: operation,
                revision: revision,
                deadline_us: deadline,
                recipient_receipt: %{recipient_id: recipient} = entry,
                refund_id: refund_id,
                processed_receipt_id: receipt_id
              } = fields
          } = evidence
        )
        when map_size(fields) == 9 do
      with true <- valid_technical_pin?(id, claim, operation, revision, deadline),
           true <- uuid?(refund_id) and uuid?(receipt_id),
           true <- valid?(entry, recipient),
           {:ok, ^entry} <- receipt(recipient),
           {:ok, ^fields} <- NewYou.Proof.PlanPaymentObservation.verify(evidence) do
        {:ok, fields}
      else
        _ -> @denied
      end
    end

    def terminal_authority(_), do: @denied

    @doc "Terminal-only source matching; never an exercisable or consumed right."
    @spec terminal_allowed?(term(), term(), term(), term()) :: boolean()
    def terminal_allowed?(candidate, binding, row, right) do
      terminal_state?(row, right) and matching_receipt?(candidate, binding, right, row.locale)
    end

    defp terminal_state?(
           %{state: :active, recovery_required: true} = row,
           right
         ),
         do: terminal_original?(row, right)

    defp terminal_state?(
           %{state: :closed, recovery_required: false} = row,
           right
         ),
         do: terminal_original?(row, right)

    defp terminal_state?(_, _), do: false

    defp terminal_original?(
           %{
             claim_id: claim,
             accepted_at: nil,
             delivery_id: nil,
             started_scoring_at: %DateTime{},
             answers: answers
           } = row,
           %{state: :ended, claim_id: claim, consumed_delivery_id: nil, consumed_at: nil} = right
         )
         when is_binary(claim) and is_map(answers) and map_size(answers) > 0,
         do: same_attempt_right?(row, right)

    defp terminal_original?(_, _), do: false

    @doc "Bind terminal authority to the exact immutable saved attempt tuple."
    @spec terminal_matches?(term(), term(), term(), term()) :: boolean()
    def terminal_matches?(
          %{
            attempt_id: id,
            claim_id: claim,
            attempt_operation_id: operation,
            revision: revision,
            deadline_us: deadline,
            recipient_receipt: %{
              recipient_id: recipient,
              purchase_id: purchase,
              right_id: right_id,
              payment_id: payment,
              author_id: author,
              binding: binding,
              locale: locale
            }
          },
          %{
            id: id,
            claim_id: claim,
            operation_id: operation,
            revision: revision,
            recipient_id: recipient,
            purchase_id: purchase,
            right_id: right_id,
            author_id: author,
            candidate_id: candidate,
            locale: locale,
            deadline: %DateTime{} = deadline_at
          } = row,
          %{id: candidate} = binding,
          %{
            id: right_id,
            recipient_id: recipient,
            purchase_id: purchase,
            payment_id: payment,
            claim_id: claim
          } = right
        ),
        do:
          terminal_state?(row, right) and DateTime.to_unix(deadline_at, :microsecond) == deadline

    def terminal_matches?(_, _, _, _), do: false

    @doc "Check an actual persisted attempt and locked right refer to the identical original source."
    @spec same_attempt_right?(term(), term()) :: boolean()
    def same_attempt_right?(
          %{recipient_id: recipient, purchase_id: purchase, right_id: right},
          %{recipient_id: recipient, purchase_id: purchase, id: right}
        ),
        do: true

    def same_attempt_right?(_, _), do: false

    defp receipt(recipient) do
      with true <- uuid?(recipient),
           registry when is_map(registry) <- Application.get_env(:new_you, @registry, %{}),
           {:ok, entry} <- Map.fetch(registry, recipient),
           true <- valid?(entry, recipient) do
        {:ok, entry}
      else
        _ -> @denied
      end
    end

    defp valid?(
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
           } = entry,
           recipient
         )
         when map_size(entry) == 9 and locale in ["en", "af"] do
      Enum.all?([recipient, purchase, payment, right, author], &uuid?/1) and
        binding?(binding) and method_pin?(pin) and digest?(source_digest)
    end

    defp valid?(_, _), do: false

    defp binding?(%{id: id, version: version, digest: digest, reviews: reviews} = binding)
         when map_size(binding) == 4 and is_integer(version) and version in 1..2_147_483_647 and
                is_map(reviews) and map_size(reviews) == 5 do
      uuid?(id) and digest?(digest) and
        Enum.all?(~w(methodology content en af editorial), &uuid?(Map.get(reviews, &1)))
    end

    defp binding?(_), do: false

    defp method_pin?(%{id: id, version: version, digest: digest} = pin)
         when map_size(pin) == 3 and is_integer(version) and version in 1..2_147_483_647 do
      is_binary(id) and byte_size(id) in 1..48 and Regex.match?(~r/\A[a-z][a-z0-9_-]*\z/, id) and
        digest?(digest)
    end

    defp method_pin?(_), do: false

    defp uuid?(value),
      do: is_binary(value) and byte_size(value) == 36 and Ecto.UUID.cast(value) == {:ok, value}

    defp digest?(value),
      do:
        is_binary(value) and byte_size(value) == 64 and Regex.match?(~r/\A[0-9a-f]{64}\z/, value)
  end
end
