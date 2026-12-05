if Mix.env() == :dev do
  defmodule NewYou.Commerce.PaystackCampaign do
    @moduledoc """
    Operator entry points for one isolated Paystack TEST campaign.

    Run stages in order in a campaign-bound DEV shell. Pause before hosted
    completion and whenever an existing operation guard requires owner approval.
    Keep session credentials, checkout capabilities and provider references private.
    """

    alias NewYou.{Commerce, Entitlements, Identity, Privacy}

    alias NewYou.Commerce.{
      FixtureRefund,
      HostedCheckout,
      HostedPaymentEvidence,
      HostedPaymentReceipt,
      OfferAdmission,
      PaystackCampaignTransport,
      OfferCatalogue,
      PaystackExcessBinding,
      PaystackRefundDispatch,
      PaystackRefundIntent,
      PaystackRefundRound,
      VerifiedPayment
    }

    require Ash.Query

    @scope %{
      provider: :paystack,
      integration: :voelgoedwinkel,
      environment: :test,
      channel: :card
    }

    def register do
      with :ok <- bound() do
        id = Ecto.UUID.generate()
        email = "checkout-#{id}@example.test"
        password = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

        request =
          Map.merge(Application.fetch_env!(:new_you, :identity_registration_legal_versions), %{
            operation_id: id,
            first_name: "Proof",
            surname: "Participant",
            email: email,
            password: password,
            preferred_language: :en,
            confirmed_age_18?: true
          })

        with {:ok, registration} <- Identity.register(request),
             {:ok, :verified} <- Identity.verify_email(registration.verification_proof),
             {:ok, credentials} <- Identity.authenticate_password(email, password) do
          {:ok, %{payer_id: registration.account_id, credentials: credentials}}
        end
      end
    end

    def prepare(credentials) do
      authority = %{credentials: credentials}

      with :ok <- bound(),
           {:ok, %{amount_minor: 39_900}} <- OfferCatalogue.prepare_development_plan(credentials),
           :ok <- Privacy.register_development_checkout_subject(credentials),
           {:ok, quote} <- OfferAdmission.quote(authority, %{product: :plan, language: :en}) do
        OfferAdmission.accept(
          authority,
          Map.take(quote, [:operation_id, :quote_id, :disclosure_fingerprint])
        )
      end
    end

    def initialize_primary(credentials, purchase_id) do
      with :ok <- bound(),
           {:ok, snapshot} <- OfferAdmission.snapshot(credentials, purchase_id),
           {:ok, _} <- HostedCheckout.prepare(credentials, snapshot, @scope) do
        HostedCheckout.initialize(credentials, snapshot, @scope)
      end
    end

    def qualify_primary(credentials, purchase_id) do
      with :ok <- bound(),
           {:ok, snapshot} <- OfferAdmission.snapshot(credentials, purchase_id),
           :ok <- verify_primary(credentials, purchase_id, snapshot.attempt_id),
           {:ok, %VerifiedPayment{id: id}} <-
             VerifiedPayment
             |> Ash.Query.filter(purchase_id == ^purchase_id and collection_kind == :primary)
             |> Ash.read_one(authorize?: false) do
        with {:ok, open} <- Commerce.open_plan_payment_consequences(purchase_id),
             :ok <- deliver_plan(open),
             {:ok, _} <- plan_right(credentials, purchase_id) do
          Commerce.bind_paystack_excess_reference(id)
        end
      else
        {:error, _} = error -> error
        _ -> {:error, :primary_payment_unavailable}
      end
    end

    defp verify_primary(credentials, purchase_id, attempt_id) do
      case Commerce.paystack_test_payment_status(credentials, purchase_id) do
        {:ok, %{status: :verified}} ->
          :ok

        {:ok, %{status: :unresolved}} ->
          with :ok <- HostedPaymentEvidence.verify_due(attempt_id),
               {:ok, %{status: :verified}} <-
                 Commerce.paystack_test_payment_status(credentials, purchase_id) do
            :ok
          else
            {:ok, %{status: :unresolved, reason: reason}} ->
              {:error, {:primary_payment_unresolved, reason}}

            _ ->
              {:error, :primary_payment_unavailable}
          end

        _ ->
          {:error, :primary_payment_unavailable}
      end
    end

    def initialize_secondary(binding_id, operation_id) do
      with :ok <- bound(), do: HostedCheckout.initialize_excess(binding_id, operation_id)
    end

    def qualify_secondary(binding_id, operation_id) do
      with :ok <- bound(),
           {:ok, :qualified} <- HostedPaymentEvidence.verify_excess(binding_id, operation_id) do
        reserve_secondary(binding_id, operation_id)
      else
        {:ok, :quarantined} -> {:error, :secondary_payment_quarantined}
        {:ok, _} -> {:error, :secondary_payment_unresolved}
        {:error, _} = error -> error
      end
    end

    def reserve_secondary(binding_id, operation_id) do
      with :ok <- bound(),
           {:ok, %PaystackExcessBinding{primary_payment: %{purchase_id: purchase_id}}} <-
             Ash.get(PaystackExcessBinding, binding_id,
               load: [:primary_payment],
               authorize?: false
             ),
           {:ok, %HostedPaymentReceipt{id: receipt_id}} <-
             HostedPaymentReceipt
             |> Ash.Query.filter(
               excess_verify_operation.binding_id == ^binding_id and
                 excess_verify_operation_id == ^operation_id
             )
             |> Ash.read_one(authorize?: false),
           {:ok, %VerifiedPayment{id: payment_id}} <-
             VerifiedPayment
             |> Ash.Query.filter(
               purchase_id == ^purchase_id and collection_kind == :excess and
                 provider_receipt_id == ^receipt_id
             )
             |> Ash.read_one(authorize?: false) do
        Commerce.reserve_paystack_excess(payment_id)
      else
        _ -> {:error, :qualified_excess_unavailable}
      end
    end

    def plan_right(credentials, purchase_id) do
      with :ok <- bound(),
           {:ok, rights} <- Entitlements.plan_rights(credentials),
           [right] <- Enum.filter(rights, &(&1.purchase_id == purchase_id)) do
        {:ok, right}
      else
        _ -> {:error, :plan_right_unavailable}
      end
    end

    def dispatch(intent_id, digest) do
      with :ok <- bound(), do: PaystackRefundDispatch.dispatch_owned_excess(intent_id, digest)
    end

    def reconcile(intent_id, digest) do
      with :ok <- bound(),
           :ok <- PaystackRefundRound.run(intent_id, digest),
           {:ok, %PaystackRefundIntent{request_digest: ^digest, reconcile_round: 1}} <-
             Ash.get(PaystackRefundIntent, intent_id, authorize?: false) do
        scheduled_result(PaystackCampaignTransport.scheduled_disposition())
      else
        {:error, _} = error -> error
        _ -> {:error, :scheduled_round_not_reserved}
      end
    end

    defp scheduled_result(:finished) do
      case PaystackCampaignTransport.scheduled_exchange_count() do
        {:ok, count} when count > 0 ->
          {:ok, %{round: 1, ledger: :finished, reserved_exchanges: count}}

        _ ->
          {:error, :scheduled_round_without_exchange}
      end
    end

    defp scheduled_result(disposition),
      do: {:error, {:scheduled_round_incomplete, disposition}}

    def outcome(credentials, intent_id) do
      with :ok <- bound(),
           {:ok, %PaystackRefundIntent{allocation: :excess} = intent} <-
             Ash.get(PaystackRefundIntent, intent_id, authorize?: false),
           {:ok, _} <- plan_right(credentials, intent.purchase_id),
           {:ok, %FixtureRefund{state: state}} <-
             FixtureRefund
             |> Ash.Query.filter(
               payment_id == ^intent.payment_id and purchase_id == ^intent.purchase_id and
                 allocation == :excess
             )
             |> Ash.read_one(authorize?: false) do
        {:ok, %{excess_obligation: state, plan_right: :held_unconsumed}}
      else
        _ -> {:error, :campaign_outcome_unavailable}
      end
    end

    defp deliver_plan(ids) do
      Enum.reduce_while(ids, :ok, fn id, :ok ->
        case Commerce.deliver_plan_payment_consequence(id) do
          {:ok, _} -> {:cont, :ok}
          error -> {:halt, error}
        end
      end)
    end

    defp bound do
      if Application.get_env(:new_you, :campaign_binding),
        do: :ok,
        else: {:error, :campaign_binding_required}
    end
  end
end
