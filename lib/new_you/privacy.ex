defmodule NewYou.Privacy do
  @moduledoc """
  Privacy & Consent owns purpose-specific permission and withdrawal truth.

  The P8-17 purpose is a development/test proof fixture only. It is not
  participant consent or a production requirement for primary-email change.
  """
  use Ash.Domain, otp_app: :new_you

  require Ash.Query

  alias NewYou.Privacy.{PurposeAuthority, PurposeEvent}

  @proof_purpose :p8_17_protected_mutation
  @proof_origin :p8_17_test_fixture

  @type p817_proof_purpose_snapshot :: %{
          required(:current_allowed_count) => non_neg_integer(),
          required(:revision) => non_neg_integer()
        }

  resources do
    resource PurposeAuthority
    resource PurposeEvent
    resource NewYou.Privacy.SyntheticDeletionScope
    resource NewYou.Privacy.FixtureDisputePurposeAuthority
    resource NewYou.Privacy.FixtureDisputePurposeEvent
    resource NewYou.Privacy.FixtureCommercialPurpose
  end

  @doc "Establish the commercial case purpose for an isolated synthetic TEST case."
  @spec allow_fixture_commercial_case(Ecto.UUID.t(), Ecto.UUID.t()) ::
          :ok | {:error, :privacy_authority_unavailable}
  if Mix.env() == :test do
    def allow_fixture_commercial_case(subject_id, case_id),
      do: NewYou.Privacy.FixtureCommercialPurposes.allow(subject_id, case_id)
  else
    def allow_fixture_commercial_case(_, _), do: {:error, :privacy_authority_unavailable}
  end

  @doc "Withdraw the exact TEST purpose. Withdrawal is terminal for this case."
  @spec withdraw_fixture_commercial_case(Ecto.UUID.t(), Ecto.UUID.t()) ::
          :ok | {:error, :privacy_authority_unavailable}
  if Mix.env() == :test do
    def withdraw_fixture_commercial_case(subject_id, case_id),
      do: NewYou.Privacy.FixtureCommercialPurposes.withdraw(subject_id, case_id)
  else
    def withdraw_fixture_commercial_case(_, _), do: {:error, :privacy_authority_unavailable}
  end

  @doc false
  def proof_purpose, do: @proof_purpose

  if Mix.env() == :dev do
    alias NewYou.Privacy.SyntheticDeletionScope

    @doc "Record the authenticated payer's local synthetic Privacy scope for one DEV checkout."
    def register_development_checkout_subject(credentials) do
      result =
        NewYou.Repo.without_query_telemetry(fn ->
          Ash.transact(SyntheticDeletionScope, fn -> register_development_subject(credentials) end)
        end)

      case result do
        {:ok, :ok} -> :ok
        _ -> {:error, :privacy_authority_unavailable}
      end
    end

    defp register_development_subject(credentials) do
      with {:ok, %{"payer_id" => id}} <- NewYou.LocalConfig.paystack_development_plan(),
           {:ok, %{account_id: ^id}} <- NewYou.Identity.authorize_canonical_session(credentials) do
        register_development_subject(id, locked_development_subject(id))
      end
    end

    @doc false
    def require_development_checkout_subject_locked(id) do
      case NewYou.LocalConfig.paystack_development_plan() do
        {:ok, %{"payer_id" => ^id}} -> require_development_reconciliation_subject_locked(id)
        _ -> {:error, :purchase_unavailable}
      end
    end

    @doc false
    def require_development_reconciliation_subject_locked(id) do
      with true <- Ash.DataLayer.in_transaction?(SyntheticDeletionScope),
           {:ok, %{suppressed?: false}} <- locked_development_subject(id) do
        :ok
      else
        _ -> {:error, :purchase_unavailable}
      end
    end

    @doc false
    def require_development_reconciliation_subject_current(id) do
      with true <- Ash.DataLayer.in_transaction?(SyntheticDeletionScope),
           {:ok, %{suppressed?: false}} <-
             SyntheticDeletionScope
             |> Ash.Query.filter(subject_id == ^id)
             |> Ash.read_one(authorize?: false) do
        :ok
      else
        _ -> {:error, :purchase_unavailable}
      end
    end

    defp register_development_subject(_, {:ok, %{suppressed?: false}}), do: :ok

    defp register_development_subject(id, {:ok, nil}) do
      case Ash.create(SyntheticDeletionScope, %{subject_id: id},
             action: :register,
             authorize?: false
           ) do
        {:ok, _} -> :ok
        error -> error
      end
    end

    defp register_development_subject(_, _), do: {:error, :privacy_authority_unavailable}

    defp locked_development_subject(id) do
      SyntheticDeletionScope
      |> Ash.Query.filter(subject_id == ^id)
      |> Ash.Query.lock(:for_update)
      |> Ash.read_one(authorize?: false)
    end
  end

  @spec grant_p817_proof_purpose(binary(), binary()) ::
          {:ok, :allowed | :already_allowed}
          | {:error, :withdrawn | :privacy_authority_unavailable}

  @spec withdraw_p817_proof_purpose(binary(), binary()) ::
          {:ok, :withdrawn | :already_withdrawn} | {:error, term()}

  if Mix.env() in [:dev, :test] do
    @doc "Create one operation-bound P8-17 proof purpose. This is not production consent."
    def grant_p817_proof_purpose(subject_id, operation_id) do
      with {:ok, subject_id} <- Ecto.UUID.cast(subject_id),
           {:ok, operation_id} <- Ecto.UUID.cast(operation_id) do
        transaction_result =
          Ash.transact([PurposeAuthority, PurposeEvent], fn ->
            grant_locked(subject_id, operation_id)
          end)

        case transaction_result do
          {:ok, {:ok, :withdrawn}} -> {:error, :withdrawn}
          {:ok, {:ok, result}} -> {:ok, result}
          _ -> resolve_grant_failure(subject_id, operation_id)
        end
      else
        _ -> {:error, :privacy_authority_unavailable}
      end
    rescue
      _ -> resolve_grant_failure(subject_id, operation_id)
    catch
      _, _ -> resolve_grant_failure(subject_id, operation_id)
    end

    @doc """
    Withdraw a P8-17 proof purpose and record its event in the same transaction.
    A repeat returns `:already_withdrawn`. An absent purpose returns
    `{:error, :missing}`. A failed write can return its Ash error.
    """
    def withdraw_p817_proof_purpose(subject_id, operation_id) do
      with {:ok, subject_id} <- Ecto.UUID.cast(subject_id),
           {:ok, operation_id} <- Ecto.UUID.cast(operation_id),
           {:ok, result} <-
             Ash.transact([PurposeAuthority, PurposeEvent], fn ->
               withdraw_locked(subject_id, operation_id)
             end) do
        case result do
          {:ok, :missing} -> {:error, :missing}
          result -> result
        end
      else
        _ -> {:error, :privacy_authority_unavailable}
      end
    rescue
      _ -> {:error, :privacy_authority_unavailable}
    catch
      _, _ -> {:error, :privacy_authority_unavailable}
    end
  else
    @doc false
    def grant_p817_proof_purpose(_, _), do: {:error, :privacy_authority_unavailable}

    @doc false
    def withdraw_p817_proof_purpose(_, _), do: {:error, :privacy_authority_unavailable}
  end

  if Mix.env() in [:dev, :test] do
    @doc false
    def current_p817_proof_purpose(subject_id, operation_id) do
      with {:ok, subject_id} <- Ecto.UUID.cast(subject_id),
           {:ok, operation_id} <- Ecto.UUID.cast(operation_id),
           {:ok, record} <- current_record(subject_id, operation_id) do
        case record do
          nil -> {:ok, :missing}
          %{state: :allowed} -> {:ok, :allowed}
          %{state: :withdrawn} -> {:ok, :withdrawn}
        end
      else
        _ -> {:error, :privacy_authority_unavailable}
      end
    rescue
      _ -> {:error, :privacy_authority_unavailable}
    catch
      _, _ -> {:error, :privacy_authority_unavailable}
    end

    @doc "Return only the current allowed P8-17 proof-purpose count for a minimized Analytics projection."
    @spec current_p817_proof_purpose_count() ::
            {:ok, non_neg_integer()} | {:error, :privacy_authority_unavailable}
    def current_p817_proof_purpose_count do
      query =
        Ash.Query.filter(PurposeAuthority, purpose == ^@proof_purpose and state == :allowed)

      case Ash.count(query, domain: __MODULE__, authorize?: false) do
        {:ok, count} -> {:ok, count}
        {:error, _} -> {:error, :privacy_authority_unavailable}
      end
    rescue
      _ -> {:error, :privacy_authority_unavailable}
    catch
      _, _ -> {:error, :privacy_authority_unavailable}
    end

    @doc """
    Return the minimized P8-17 source snapshot for an Analytics projection.

    Grants create authority version 1, terminal withdrawals increment it, and
    this resource exposes no delete action. The sum of authority versions is
    therefore monotonic for supported source mutations. State and version are
    read together in one Ash query, so the snapshot comes from one statement
    snapshot. The result contains no subject or operation identifiers.
    """
    @spec current_p817_proof_purpose_snapshot() ::
            {:ok, p817_proof_purpose_snapshot()} | {:error, :privacy_authority_unavailable}
    def current_p817_proof_purpose_snapshot do
      query =
        PurposeAuthority
        |> Ash.Query.filter(purpose == ^@proof_purpose)

      aggregates = [
        {:current_allowed_count, :count, query: [filter: [state: :allowed]]},
        {:revision, :sum, [field: :version, default: 0]}
      ]

      case Ash.aggregate(query, aggregates, domain: __MODULE__, authorize?: false) do
        {:ok, %{current_allowed_count: count, revision: revision}}
        when is_integer(count) and count >= 0 and is_integer(revision) and revision >= 0 ->
          {:ok, %{current_allowed_count: count, revision: revision}}

        {:error, _} ->
          {:error, :privacy_authority_unavailable}

        _ ->
          {:error, :privacy_authority_unavailable}
      end
    rescue
      _ -> {:error, :privacy_authority_unavailable}
    catch
      _, _ -> {:error, :privacy_authority_unavailable}
    end

    @doc false
    def require_current_p817_proof_purpose_locked(subject_id, operation_id) do
      with :ok <- owner_read_checkpoint(),
           true <- Ash.DataLayer.in_transaction?(PurposeAuthority),
           {:ok, subject_id} <- Ecto.UUID.cast(subject_id),
           {:ok, operation_id} <- Ecto.UUID.cast(operation_id),
           {:ok, record} <- current_record(subject_id, operation_id, lock?: true),
           %{state: :allowed} <- record do
        :ok
      else
        {:error, :privacy_authority_unavailable} ->
          {:error, :privacy_authority_unavailable}

        _ ->
          {:error, :privacy_authority_denied}
      end
    rescue
      _ -> {:error, :privacy_authority_unavailable}
    catch
      _, _ -> {:error, :privacy_authority_unavailable}
    end
  else
    def current_p817_proof_purpose(_, _), do: {:error, :privacy_authority_unavailable}

    @doc "Return the current allowed P8-17 proof-purpose count without subject identifiers."
    @spec current_p817_proof_purpose_count() ::
            {:ok, non_neg_integer()} | {:error, :privacy_authority_unavailable}
    def current_p817_proof_purpose_count, do: {:error, :privacy_authority_unavailable}

    @doc "Return the current minimized P8-17 source snapshot for Analytics."
    @spec current_p817_proof_purpose_snapshot() ::
            {:ok, p817_proof_purpose_snapshot()} | {:error, :privacy_authority_unavailable}
    def current_p817_proof_purpose_snapshot, do: {:error, :privacy_authority_unavailable}

    def require_current_p817_proof_purpose_locked(_, _),
      do: {:error, :privacy_authority_unavailable}
  end

  defp grant_locked(subject_id, operation_id) do
    case current_record(subject_id, operation_id, lock?: true) do
      {:ok, nil} ->
        with :ok <- grant_missing_checkpoint(),
             {:ok, authority} <-
               Ash.create(
                 PurposeAuthority,
                 %{
                   subject_id: subject_id,
                   source_operation_id: operation_id,
                   purpose: @proof_purpose,
                   state: :allowed,
                   origin: @proof_origin,
                   version: 1
                 },
                 action: :grant_proof_only,
                 authorize?: false
               ),
             {:ok, _event} <- record_event(authority, :granted, 1) do
          {:ok, :allowed}
        end

      {:ok, %{state: :allowed}} ->
        {:ok, :already_allowed}

      {:ok, %{state: :withdrawn}} ->
        {:ok, :withdrawn}

      _ ->
        {:error, :privacy_authority_unavailable}
    end
  end

  defp resolve_grant_failure(subject_id, operation_id) do
    case current_record(subject_id, operation_id) do
      {:ok, %{state: :allowed}} -> {:ok, :already_allowed}
      {:ok, %{state: :withdrawn}} -> {:error, :withdrawn}
      _ -> {:error, :privacy_authority_unavailable}
    end
  rescue
    _ -> {:error, :privacy_authority_unavailable}
  catch
    _, _ -> {:error, :privacy_authority_unavailable}
  end

  defp withdraw_locked(subject_id, operation_id) do
    case current_record(subject_id, operation_id, lock?: true) do
      {:ok, %{state: :allowed} = authority} ->
        next_version = authority.version + 1

        with {:ok, withdrawn} <-
               Ash.update(
                 authority,
                 %{version: next_version},
                 action: :withdraw_proof_only,
                 authorize?: false
               ),
             {:ok, _event} <- record_event(withdrawn, :withdrawn, next_version) do
          {:ok, :withdrawn}
        end

      {:ok, %{state: :withdrawn}} ->
        {:ok, :already_withdrawn}

      {:ok, nil} ->
        {:ok, :missing}

      _ ->
        {:error, :privacy_authority_unavailable}
    end
  end

  defp record_event(authority, transition, version) do
    Ash.create(
      PurposeEvent,
      %{
        authority_id: authority.id,
        subject_id: authority.subject_id,
        source_operation_id: authority.source_operation_id,
        purpose: @proof_purpose,
        transition: transition,
        origin: @proof_origin,
        version: version
      },
      action: :record_transition,
      authorize?: false
    )
  end

  defp current_record(subject_id, operation_id, opts \\ []) do
    query =
      PurposeAuthority
      |> Ash.Query.filter(
        subject_id == ^subject_id and purpose == ^@proof_purpose and
          source_operation_id == ^operation_id
      )

    query =
      if Keyword.get(opts, :lock?, false), do: Ash.Query.lock(query, :for_update), else: query

    Ash.read_one(query, authorize?: false)
  end

  if Mix.env() == :test do
    defp owner_read_checkpoint, do: NewYou.Proof.P817PrivacySeam.checkpoint(:owner_read)

    defp grant_missing_checkpoint,
      do: NewYou.Proof.P817PrivacySeam.checkpoint(:grant_after_missing)
  else
    defp owner_read_checkpoint, do: :ok
    defp grant_missing_checkpoint, do: :ok
  end
end
