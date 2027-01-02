defmodule NewYou.Communications do
  @moduledoc """
  Communications owns the durable message obligation, attempt admissions and
  delivery evidence. Identity establishes the intent inside its source transaction.
  Verification uses its authorized encrypted capability. Magic login obtains a
  transient serialization of the same current proof from Identity. The id-only executor rechecks current owners,
  commits admission, then invokes its provider outside authoritative transactions.
  Provider evidence never changes Identity truth. Production egress is disabled.
  """
  if Mix.env() == :test do
    @doc "Run one bounded TEST inbox sweep. Resume with the last timestamp and ID, or nil for a new sweep."
    @spec run_assessment_reminders(nil | {DateTime.t(), Ecto.UUID.t()}) ::
            {:ok, list()} | {:error, term()}
    def run_assessment_reminders(cursor) do
      with {:ok, rows} <- NewYou.Temperament.Attempts.due(cursor) do
        {:ok,
         Enum.map(rows, fn row ->
           result =
             cond do
               row.recovery_required ->
                 NewYou.Temperament.Attempts.reconcile(row.id)

               DateTime.before?(DateTime.utc_now(), row.deadline) ->
                 execute_assessment_warning(row.id)

               true ->
                 NewYou.Temperament.Attempts.expire(row.id)
             end

           {{row.warning_at, row.id}, result}
         end)}
      end
    end

    @doc "Post one due reminder into the synthetic participant inbox, with no external transport."
    @spec execute_assessment_warning(Ecto.UUID.t()) :: {:ok, :posted} | {:error, :unavailable}
    defdelegate execute_assessment_warning(id),
      to: NewYou.Communications.AssessmentInbox,
      as: :execute

    @doc """
    Explicitly post one due external TEST inbox warning with the exact signed
    fixture authority and current original attempt. No generic worker, provider
    dispatch, deadline or credit effect. A nested acknowledgement is not proof
    of commitment until the enclosing transaction commits.
    """
    @spec execute_external_assessment_warning(term()) ::
            {:ok, :posted} | {:error, :unavailable}
    defdelegate execute_external_assessment_warning(evidence),
      to: NewYou.Communications.AssessmentInbox,
      as: :execute_external

    @doc """
    Render only the current recipient's committed, still-relevant external TEST
    inbox warning. Reject enclosing transactions and stale or restricted
    source/right/claim/session/purpose, without exposing receipt authority.
    """
    @spec external_assessment_warning(map(), Ecto.UUID.t()) ::
            {:ok, map()} | {:error, :unavailable}
    defdelegate external_assessment_warning(credentials, id),
      to: NewYou.Communications.AssessmentInbox,
      as: :read_external

    @doc "Render only a posted, still relevant reminder for its current participant."
    @spec assessment_warning(map(), Ecto.UUID.t()) :: {:ok, map()} | {:error, :unavailable}
    defdelegate assessment_warning(credentials, id),
      to: NewYou.Communications.AssessmentInbox,
      as: :read
  end

  @doc "Confirm the fixed policy for implemented verification and magic-login records. Preserve original source associations; execution rechecks Identity eligibility. This does not inspect individual records."
  @spec review_identity_reconciliation(String.t(), String.t()) :: {:ok, map()}
  def review_identity_reconciliation(candidate_id, canonical_id) do
    {:ok,
     %{
       "policy" => "preserve_original_account_association",
       "candidate_id" => candidate_id,
       "canonical_id" => canonical_id,
       "commands" => []
     }}
  end

  use Ash.Domain, otp_app: :new_you

  alias NewYou.Communications.{EnvelopeNonce, MessageIntent, ProtectedEnvelope}

  resources do
    resource MessageIntent
    resource NewYou.Communications.AssessmentReminder
    resource ProtectedEnvelope
    resource EnvelopeNonce
    resource NewYou.Communications.DeliveryAttempt
  end

  @typedoc "Executor disposition after processing an intent. It does not certify delivery."
  @type execution_result :: :closed | :waiting | :held | :source_invalid | :processed

  @typedoc "Observations admissible through authenticated provider reconciliation."
  @type evidence_outcome ::
          :accepted
          | :delivered
          | :rejected_before_submission
          | :bounced_or_failed
          | :unknown
          | :confirmed_no_operation

  @doc "Execute a trusted id-only delivery job. Public HTTP callers must not expose this internal boundary."
  @spec execute(binary()) :: {:ok, execution_result()} | {:error, term()}
  def execute(id), do: NewYou.Communications.Executor.execute(id)

  @doc "Accept only authenticated bounded provider evidence for an existing attempt. No operator bypass is provided."
  @spec reconcile(binary(), evidence_outcome(), String.t(), binary()) ::
          {:ok, :recorded} | {:error, term()}
  def reconcile(id, outcome, reference, signature),
    do: NewYou.Communications.Executor.reconcile(id, outcome, reference, signature)

  @magic_login_fields [
    :source_operation_id,
    :source_reference,
    :destination,
    :destination_provenance,
    :destination_authorized_at,
    :locale,
    :role,
    :source_purpose,
    :render_schema,
    :content_item_id,
    :content_version_id,
    :translation_version_id,
    :content_sha256,
    :platform_name,
    :render_digest
  ]

  @doc "Establish a magic-login delivery obligation without retaining its bearer."
  @spec establish_magic_login(map()) ::
          {:ok, MessageIntent.t()} | {:error, :magic_login_unavailable}
  def establish_magic_login(attrs) when is_map(attrs) do
    with true <- valid_magic_login_attrs?(attrs),
         {:ok, content_binding} <- NewYou.Content.MagicLoginMessage.binding(attrs.locale) do
      platform_name = NewYou.platform_name()
      render_schema = "magic-login-v1"

      render_digest =
        :crypto.hash(
          :sha256,
          :erlang.term_to_binary({render_schema, platform_name}, [:deterministic])
        )
        |> Base.encode16(case: :lower)

      params =
        attrs
        |> Map.take([
          :source_operation_id,
          :source_reference,
          :destination,
          :destination_provenance,
          :destination_authorized_at,
          :locale,
          :role,
          :source_purpose,
          :render_schema
        ])
        |> Map.merge(content_binding)
        |> Map.merge(%{platform_name: platform_name, render_digest: render_digest})

      transact_magic_login(params)
    else
      _ -> {:error, :magic_login_unavailable}
    end
  rescue
    _ -> {:error, :magic_login_unavailable}
  end

  def establish_magic_login(_), do: {:error, :magic_login_unavailable}

  @doc "Establish a held, development-only primary-email-change confirmation obligation."
  @spec establish_primary_email_change_confirmation(map()) ::
          {:ok, MessageIntent.t()} | {:error, :email_change_obligation_unavailable}
  def establish_primary_email_change_confirmation(attrs) when is_map(attrs) do
    with true <- attrs[:destination_provenance] == "identity_primary_email_change_issuance",
         true <- attrs[:role] == :email_change_confirmation,
         true <- attrs[:source_purpose] == "email_change_confirmation",
         true <- attrs[:render_schema] == "email-change-confirmation-v1",
         true <- attrs[:locale] in ["en", "af"],
         {:ok, content} <-
           NewYou.Content.PrimaryEmailChangeMessage.binding(
             :email_change_confirmation,
             attrs.locale,
             Map.get(attrs, :content_context, :p8_16)
           ) do
      platform_name = NewYou.platform_name()
      render_schema = "email-change-confirmation-v1"

      render_digest =
        :crypto.hash(
          :sha256,
          :erlang.term_to_binary({render_schema, platform_name}, [:deterministic])
        )
        |> Base.encode16(case: :lower)

      params =
        attrs
        |> Map.take([
          :source_operation_id,
          :source_reference,
          :destination,
          :destination_provenance,
          :destination_authorized_at,
          :locale
        ])
        |> Map.merge(content)
        |> Map.merge(%{
          role: :email_change_confirmation,
          source_purpose: "email_change_confirmation",
          render_schema: render_schema,
          platform_name: platform_name,
          render_digest: render_digest
        })

      transact_email_change_intent(params, :establish_email_change_confirmation)
    else
      _ -> {:error, :email_change_obligation_unavailable}
    end
  rescue
    _ -> {:error, :email_change_obligation_unavailable}
  end

  def establish_primary_email_change_confirmation(_),
    do: {:error, :email_change_obligation_unavailable}

  @doc "Establish an unbound held security notice. The approved support token remains unresolved."
  @spec establish_primary_email_change_notice(map()) ::
          {:ok, MessageIntent.t()} | {:error, :email_change_obligation_unavailable}
  def establish_primary_email_change_notice(attrs) when is_map(attrs) do
    with true <- attrs[:destination_provenance] == "identity_primary_email_change_old_address",
         true <- attrs[:role] == :email_change_old_address_notice,
         true <- attrs[:locale] in ["en", "af"],
         {:ok, content} <-
           NewYou.Content.PrimaryEmailChangeMessage.binding(
             :email_change_old_address_notice,
             attrs.locale,
             Map.get(attrs, :content_context, :p8_16)
           ) do
      platform_name = NewYou.platform_name()
      render_schema = "email-change-old-address-notice-v1"

      render_digest =
        :crypto.hash(
          :sha256,
          :erlang.term_to_binary({render_schema, platform_name}, [:deterministic])
        )
        |> Base.encode16(case: :lower)

      params =
        attrs
        |> Map.take([
          :source_operation_id,
          :source_reference,
          :destination,
          :destination_provenance,
          :destination_authorized_at,
          :locale
        ])
        |> Map.merge(content)
        |> Map.merge(%{platform_name: platform_name, render_digest: render_digest})

      transact_email_change_intent(params, :establish_email_change_notice)
    else
      _ -> {:error, :email_change_obligation_unavailable}
    end
  rescue
    _ -> {:error, :email_change_obligation_unavailable}
  end

  def establish_primary_email_change_notice(_),
    do: {:error, :email_change_obligation_unavailable}

  defp transact_email_change_intent(params, action) do
    expected =
      Map.merge(params, %{
        source_owner: "identity",
        dispatch_disposition: :held,
        support_contact: nil
      })

    with {:ok, %MessageIntent{} = intent} <-
           Ash.create(MessageIntent, Map.drop(params, [:role, :source_purpose, :render_schema]),
             action: action,
             domain: __MODULE__,
             authorize?: false,
             upsert?: true,
             upsert_identity: :causal_obligation,
             upsert_fields: [],
             touch_update_defaults?: false
           ),
         true <- Enum.all?(Map.keys(expected), &(Map.get(intent, &1) == Map.get(expected, &1))) do
      {:ok, intent}
    else
      _ -> {:error, :email_change_obligation_unavailable}
    end
  end

  defp transact_magic_login(params) do
    case Ash.transact([MessageIntent], fn -> establish_magic_login_intent(params) end) do
      {:ok, {:ok, %MessageIntent{} = intent}} -> {:ok, intent}
      _ -> {:error, :magic_login_unavailable}
    end
  end

  defp valid_magic_login_attrs?(attrs) do
    attrs[:role] == :magic_login and attrs[:source_purpose] == "magic_login" and
      attrs[:render_schema] == "magic-login-v1" and
      attrs[:destination_provenance] == "identity_magic_login_issuance" and
      attrs[:locale] in ["en", "af"]
  end

  defp establish_magic_login_intent(params) do
    with {:ok, intent} <-
           Ash.create(MessageIntent, params,
             action: :establish,
             domain: __MODULE__,
             authorize?: false,
             upsert?: true,
             upsert_identity: :causal_obligation,
             upsert_fields: [],
             touch_update_defaults?: false
           ),
         true <- Enum.all?(@magic_login_fields, &(Map.get(intent, &1) == Map.get(params, &1))) do
      {:ok, intent}
    else
      _ -> {:error, :magic_login_unavailable}
    end
  end

  @password_reset_fields [
    :source_operation_id,
    :source_reference,
    :destination,
    :destination_provenance,
    :destination_authorized_at,
    :locale,
    :role,
    :source_purpose,
    :render_schema,
    :content_item_id,
    :content_version_id,
    :translation_version_id,
    :content_sha256,
    :platform_name,
    :render_digest
  ]

  @doc """
  Establishes an Identity-authorized password-reset obligation without its bearer.

  The persisted render schema selects historical P8-12 or bounded WELL-136 Content
  applicability. Current eligibility is required now and again before delivery.
  Identical source-operation retries reuse the existing obligation; conflicting
  bindings fail closed. Establishment never proves delivery or changes Identity.
  """
  @spec establish_password_reset(map()) ::
          {:ok, MessageIntent.t()} | {:error, :password_reset_unavailable}
  def establish_password_reset(attrs) when is_map(attrs) do
    with true <- valid_password_reset_attrs?(attrs),
         {:ok, content_binding} <- password_reset_binding(attrs.locale, attrs.render_schema) do
      platform_name = NewYou.platform_name()
      render_schema = attrs.render_schema

      render_digest =
        :crypto.hash(
          :sha256,
          :erlang.term_to_binary({render_schema, platform_name}, [:deterministic])
        )
        |> Base.encode16(case: :lower)

      params =
        attrs
        |> Map.take([
          :source_operation_id,
          :source_reference,
          :destination,
          :destination_provenance,
          :destination_authorized_at,
          :locale,
          :role,
          :source_purpose,
          :render_schema
        ])
        |> Map.merge(content_binding)
        |> Map.merge(%{platform_name: platform_name, render_digest: render_digest})

      transact_password_reset(params)
    else
      _ -> {:error, :password_reset_unavailable}
    end
  rescue
    _ -> {:error, :password_reset_unavailable}
  end

  def establish_password_reset(_), do: {:error, :password_reset_unavailable}

  defp password_reset_binding(locale, "password-reset-v1"),
    do: NewYou.Content.PasswordResetMessage.binding(locale)

  defp password_reset_binding(locale, "password-reset-well136-v1"),
    do: NewYou.Content.PasswordResetMessage.binding(locale, :well136)

  @recovery_fields [
    :source_operation_id,
    :source_reference,
    :destination,
    :destination_provenance,
    :destination_authorized_at,
    :locale,
    :role,
    :source_purpose,
    :render_schema,
    :content_item_id,
    :content_version_id,
    :translation_version_id,
    :content_sha256,
    :platform_name,
    :support_contact,
    :render_digest
  ]

  @doc "Establish the durable proof obligation in the Identity-supplied context. Ineligible Content leaves the obligation held."
  @spec establish_recovery(map(), NewYou.Identity.recovery_context()) ::
          {:ok, MessageIntent.t()} | {:error, :recovery_obligation_unavailable}
  def establish_recovery(attrs, context \\ :p8_15),
    do: establish_recovery_intent(attrs, :establish_recovery, context)

  @doc "Establish the durable completion notice for the Identity case's context. Missing eligibility preserves a held obligation."
  @spec establish_recovery_notice(map(), NewYou.Identity.recovery_context()) ::
          {:ok, MessageIntent.t()} | {:error, :recovery_obligation_unavailable}
  def establish_recovery_notice(attrs, context \\ :p8_15),
    do: establish_recovery_intent(attrs, :establish_recovery_notice, context)

  defp establish_recovery_intent(attrs, action, context)
       when is_map(attrs) and context in [:p8_15, :well183] do
    role_binding =
      case action do
        :establish_recovery ->
          %{role: :account_recovery, source_purpose: "recovery", render_schema: "recovery-v1"}

        :establish_recovery_notice ->
          %{
            role: :recovery_security_notice,
            source_purpose: "recovery_completed",
            render_schema: "recovery-notice-v1"
          }
      end

    role_binding = Map.update!(role_binding, :render_schema, &recovery_schema(&1, context))

    source_params =
      attrs
      |> Map.take([
        :source_operation_id,
        :source_reference,
        :destination,
        :destination_provenance,
        :destination_authorized_at,
        :locale
      ])

    case Ash.transact([MessageIntent], fn ->
           create_recovery_intent(source_params, role_binding, action)
         end) do
      {:ok, {:ok, %MessageIntent{} = intent}} -> {:ok, intent}
      _ -> {:error, :recovery_obligation_unavailable}
    end
  rescue
    _ -> {:error, :recovery_obligation_unavailable}
  end

  defp establish_recovery_intent(_, _, _), do: {:error, :recovery_obligation_unavailable}

  defp recovery_schema(schema, :p8_15), do: schema
  defp recovery_schema("recovery-v1", :well183), do: "recovery-well183-v1"
  defp recovery_schema("recovery-notice-v1", :well183), do: "recovery-notice-well183-v1"

  @doc false
  @spec recovery_context(map()) :: NewYou.Identity.recovery_context() | nil
  def recovery_context(%{render_schema: schema}) do
    case schema do
      schema when schema in ["recovery-v1", "recovery-notice-v1"] -> :p8_15
      schema when schema in ["recovery-well183-v1", "recovery-notice-well183-v1"] -> :well183
      _ -> nil
    end
  end

  defp create_recovery_intent(source_params, role_binding, action) do
    expected =
      Map.merge(source_params, role_binding)
      |> Map.merge(recovery_content(role_binding, source_params.locale))

    with {:ok, intent} <-
           Ash.create(MessageIntent, Map.drop(expected, [:role, :source_purpose]),
             action: action,
             domain: __MODULE__,
             authorize?: false,
             upsert?: true,
             upsert_identity: :causal_obligation,
             upsert_fields: [],
             touch_update_defaults?: false
           ),
         true <- Enum.all?(@recovery_fields, &(Map.get(intent, &1) == Map.get(expected, &1))) do
      {:ok, intent}
    else
      _ -> {:error, :recovery_obligation_unavailable}
    end
  end

  @doc false
  @spec bind_recovery_content(MessageIntent.t()) :: {:ok, MessageIntent.t()} | {:error, term()}
  def bind_recovery_content(
        %MessageIntent{
          role: role,
          dispatch_disposition: :held,
          content_item_id: nil
        } = intent
      )
      when role in [:account_recovery, :recovery_security_notice] do
    # The executor holds the intent row lock. Initial binding can recover a held
    # obligation; it never replaces a previously selected immutable version.
    content = recovery_content(intent, intent.locale)

    if NewYou.Repo.in_transaction?() and content.content_item_id != nil do
      Ash.update(
        intent,
        Map.take(content, [
          :content_item_id,
          :content_version_id,
          :translation_version_id,
          :content_sha256,
          :platform_name,
          :support_contact,
          :render_digest,
          :terminal_reason
        ]),
        action: :bind_recovery_content,
        domain: __MODULE__,
        authorize?: false
      )
    else
      {:ok, intent}
    end
  end

  def bind_recovery_content(%MessageIntent{} = intent), do: {:ok, intent}

  defp recovery_content(role_binding, locale) do
    context = recovery_context(role_binding)

    with {:ok, content} <-
           NewYou.Content.RecoveryMessage.binding(role_binding.role, locale, context),
         {:ok, support} <- recovery_support_contact(role_binding.role, context) do
      platform = NewYou.platform_name()

      Map.merge(content, %{
        platform_name: platform,
        support_contact: support,
        render_digest: recovery_render_digest(role_binding.render_schema, platform, support),
        terminal_reason: nil
      })
    else
      _ ->
        %{
          content_item_id: nil,
          content_version_id: nil,
          translation_version_id: nil,
          content_sha256: nil,
          platform_name: nil,
          support_contact: nil,
          render_digest: nil,
          terminal_reason: "content_ineligible"
        }
    end
  end

  defp recovery_support_contact(:recovery_security_notice, context),
    do: NewYou.Content.RecoveryMessage.support_contact(context)

  defp recovery_support_contact(:account_recovery, _context), do: {:ok, nil}

  @doc false
  @spec recovery_render_digest(String.t(), String.t(), String.t() | nil) :: String.t()
  def recovery_render_digest(schema, platform, support) do
    :crypto.hash(:sha256, :erlang.term_to_binary({schema, platform, support}, [:deterministic]))
    |> Base.encode16(case: :lower)
  end

  defp transact_password_reset(params) do
    case Ash.transact([MessageIntent], fn -> establish_password_reset_intent(params) end) do
      {:ok, {:ok, %MessageIntent{} = intent}} -> {:ok, intent}
      _ -> {:error, :password_reset_unavailable}
    end
  end

  defp valid_password_reset_attrs?(attrs) do
    attrs[:role] == :password_reset and attrs[:source_purpose] == "password_reset" and
      attrs[:render_schema] in ["password-reset-v1", "password-reset-well136-v1"] and
      attrs[:destination_provenance] == "identity_password_reset_issuance" and
      attrs[:locale] in ["en", "af"]
  end

  defp establish_password_reset_intent(params) do
    with {:ok, intent} <-
           Ash.create(MessageIntent, params,
             action: :establish,
             domain: __MODULE__,
             authorize?: false,
             upsert?: true,
             upsert_identity: :causal_obligation,
             upsert_fields: [],
             touch_update_defaults?: false
           ),
         true <- Enum.all?(@password_reset_fields, &(Map.get(intent, &1) == Map.get(params, &1))) do
      {:ok, intent}
    else
      _ -> {:error, :password_reset_unavailable}
    end
  end

  @development_fixtures Application.compile_env(
                          :new_you,
                          :verification_development_fixtures,
                          false
                        )

  @doc """
  Establishes an open intent and its encrypted capability in one transaction.

  The caller supplies the Identity-authorised source operation, the current
  Identity Token JTI, destination and provenance, authorisation time and locale.
  With development fixtures enabled, Communications resolves the exact pinned
  content binding for that locale. Identical causal replays return the existing
  intent; conflicting source data fails closed. A missing key or failed envelope
  write rolls back the new intent. The bearer is never returned or stored in the intent.

  This is an owner seam for a trusted source operation, not evidence of current
  send authority. The executor establishes that separately before admission.
  """
  @spec establish_verification(map(), binary()) :: {:ok, MessageIntent.t()} | {:error, atom()}
  if @development_fixtures do
    alias NewYou.Communications.EnvelopeCrypto

    @item "NEWYOU-CONTENTITEM-VERIFICATION-MESSAGE-EMAIL-ADDRESS"
    @version "NEWYOU-CONTENTVERSION-VERIFICATION-MESSAGE-EMAIL-ADDRESS-V1"
    @bindings %{
      "en" =>
        {"NEWYOU-CONTENTTRANSLATIONVERSION-VERIFICATION-MESSAGE-EMAIL-ADDRESS-EN-V1",
         "a8ceecc466497bd3d79ae9255a7f004b18461a2d6a1791028a68bcb1efd2a072"},
      "af" =>
        {"NEWYOU-CONTENTTRANSLATIONVERSION-VERIFICATION-MESSAGE-EMAIL-ADDRESS-AF-V1",
         "c3212222fdcd878af6bdc2b17895d4d6cab44e162814e2a8deee10b7fd916494"}
    }
    @source_fields [
      :source_operation_id,
      :source_reference,
      :destination,
      :destination_provenance,
      :destination_authorized_at,
      :locale,
      :content_item_id,
      :content_version_id,
      :translation_version_id,
      :content_sha256
    ]

    def establish_verification(attrs, bearer)
        when is_map(attrs) and is_binary(bearer) and byte_size(bearer) > 0 do
      case add_pinned_content_binding(attrs) do
        {:ok, attrs} ->
          if eligible?(attrs) do
            transact_verification(attrs, bearer)
          else
            {:error, :ineligible_content}
          end

        {:error, _} ->
          {:error, :ineligible_content}
      end
    rescue
      _ -> {:error, :verification_obligation_unavailable}
    end

    def establish_verification(_, _), do: {:error, :verification_obligation_unavailable}

    defp transact_verification(attrs, bearer) do
      id = Ash.UUID.generate()
      platform_name = NewYou.platform_name()

      digest =
        :crypto.hash(
          :sha256,
          :erlang.term_to_binary({"verification-v1", platform_name}, [:deterministic])
        )
        |> Base.encode16(case: :lower)

      params =
        attrs
        |> Map.take(@source_fields)
        |> Map.merge(%{id: id, platform_name: platform_name, render_digest: digest})

      case Ash.transact([MessageIntent, ProtectedEnvelope, EnvelopeNonce], fn ->
             establish(params, bearer, id)
           end) do
        {:ok, {:ok, intent}} -> {:ok, intent}
        {:ok, %MessageIntent{} = intent} -> {:ok, intent}
        _ -> {:error, :verification_obligation_unavailable}
      end
    end

    defp establish(params, bearer, id) do
      with {:ok, intent} <-
             Ash.create(MessageIntent, params,
               action: :establish,
               domain: __MODULE__,
               authorize?: false,
               upsert?: true,
               upsert_identity: :causal_obligation,
               upsert_fields: [],
               touch_update_defaults?: false
             ),
           true <- Enum.all?(@source_fields, &(Map.get(intent, &1) == Map.get(params, &1))) do
        finish_establish(intent, bearer, id)
      else
        _ -> {:error, :verification_obligation_unavailable}
      end
    end

    defp finish_establish(%{id: id} = intent, bearer, id) do
      nonce = :crypto.strong_rand_bytes(12)

      with {:ok, version, key} <- active_key(),
           {:ok, _} <-
             Ash.create(EnvelopeNonce, %{nonce: nonce},
               action: :reserve,
               domain: __MODULE__,
               authorize?: false
             ),
           {:ok, encrypted} <-
             EnvelopeCrypto.encrypt(
               key,
               {id, intent.source_reference, intent.source_purpose},
               bearer,
               nonce
             ),
           {:ok, _} <- store_envelope(intent, encrypted, version) do
        {:ok, intent}
      end
    end

    defp finish_establish(intent, _bearer, _id), do: {:ok, intent}

    defp store_envelope(intent, encrypted, version) do
      attrs =
        Map.merge(encrypted, %{
          message_intent_id: intent.id,
          source_reference: intent.source_reference,
          purpose: intent.source_purpose,
          key_version: version
        })

      Ash.create(ProtectedEnvelope, attrs, action: :store, domain: __MODULE__, authorize?: false)
    end

    defp active_key do
      case Application.get_env(:new_you, :communications_keyring) do
        %{active: version, keys: keys} when is_binary(version) and is_map(keys) ->
          case Map.get(keys, version) do
            key when is_binary(key) and byte_size(key) == 32 -> {:ok, version, key}
            _ -> {:error, :key_unavailable}
          end

        _ ->
          {:error, :key_unavailable}
      end
    end

    defp eligible?(attrs) do
      attrs[:destination_provenance] == "identity_challenge_issuance" and
        attrs[:content_item_id] == @item and attrs[:content_version_id] == @version and
        Map.get(@bindings, attrs[:locale]) ==
          {attrs[:translation_version_id], attrs[:content_sha256]}
    end

    defp add_pinned_content_binding(attrs) do
      content_fields = [
        :content_item_id,
        :content_version_id,
        :translation_version_id,
        :content_sha256
      ]

      if Enum.any?(content_fields, &Map.has_key?(attrs, &1)) do
        {:ok, attrs}
      else
        case Map.get(@bindings, attrs[:locale]) do
          {translation_version_id, content_sha256} ->
            {:ok,
             Map.merge(attrs, %{
               content_item_id: @item,
               content_version_id: @version,
               translation_version_id: translation_version_id,
               content_sha256: content_sha256
             })}

          _ ->
            {:error, :ineligible_content}
        end
      end
    end
  else
    def establish_verification(_, _), do: {:error, :ineligible_content}
  end
end
