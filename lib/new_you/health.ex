defmodule NewYou.Health do
  @moduledoc """
  Owns provenance-bearing Health assertions. Only the isolated TEST admission
  path is implemented: an exact original Plan right, current canonical
  recipient session and separate synthetic Health-storage purpose must agree.
  Nothing here grants Eligibility, Safety, treatment or a commercial right.
  """
  use Ash.Domain, otp_app: :new_you

  alias NewYou.Health.Assertion
  require Ash.Query

  resources do
    resource Assertion
  end

  @type assertion_input :: %{
          required(:operation_id) => Ecto.UUID.t(),
          required(:kind) => :observation | :correction | :retraction,
          required(:effective_at) => DateTime.t(),
          optional(:value) => :fixture_a | :fixture_b | nil,
          optional(:parent_id) => Ecto.UUID.t() | nil
        }

  @type history_item :: %{
          id: Ecto.UUID.t(),
          kind: :observation | :correction | :retraction,
          origin: :member_reported,
          value: :fixture_a | :fixture_b | nil,
          parent_id: Ecto.UUID.t() | nil,
          effective_at: DateTime.t(),
          known_at: DateTime.t(),
          version: pos_integer()
        }

  @type unavailable :: {:error, :health_unavailable}

  @type intake_assertion_input :: %{
          required(:operation_id) => Ecto.UUID.t(),
          required(:kind) => :observation | :correction | :retraction,
          required(:field_key) => atom(),
          required(:catalogue_version) => :fixture_v1,
          required(:effective_at) => DateTime.t(),
          optional(:value) =>
            :present | :negative | :unknown | :not_tested | :prefer_not_to_answer | nil,
          optional(:parent_id) => Ecto.UUID.t() | nil,
          optional(:activation_id) => Ecto.UUID.t() | nil
        }

  @type participation :: %{
          status: :partial | :complete,
          catalogue_version: :fixture_v1,
          required: [atom()],
          unresolved: [atom()],
          fields: %{atom() => atom()},
          current_ids: %{atom() => [Ecto.UUID.t()]},
          activation_id: Ecto.UUID.t() | nil,
          revision: non_neg_integer()
        }

  if Mix.env() == :test do
    @doc """
    Append a bounded fictional assertion for the verified recipient. Equivalent
    operation replay returns the same ID; competing payloads or invalid lineage
    deny without changing history. The result is durable only after the enclosing
    owner transaction commits.
    """
    @spec record_assertion(map(), Ecto.UUID.t(), assertion_input()) ::
            {:ok, Ecto.UUID.t()} | unavailable()
    defdelegate record_assertion(credentials, purchase_id, input),
      to: NewYou.Health.Assertions,
      as: :record

    @doc """
    Read the recipient's own accepted TEST assertion history for this exact
    currently exercisable original source. A denied source is not empty history.
    """
    @spec assertion_history(map(), Ecto.UUID.t()) :: {:ok, [history_item()]} | unavailable()
    defdelegate assertion_history(credentials, purchase_id),
      to: NewYou.Health.Assertions,
      as: :history

    @doc """
    Append one closed fictional catalogue assertion through the same protected
    owner transaction. A new conditional-detail effect requires the exact
    current activation; an authorized identical historical replay acknowledges
    its original ID without making that detail current again.
    """
    @spec record_intake_assertion(map(), Ecto.UUID.t(), intake_assertion_input()) ::
            {:ok, Ecto.UUID.t()} | unavailable()
    defdelegate record_intake_assertion(credentials, purchase_id, input),
      to: NewYou.Health.Assertions,
      as: :record_intake

    @doc """
    Rebuild fictional participation from committed current catalogue lineage
    for the current original source. Completion is capture only, never positive
    clinical readiness, treatment, Eligibility or a paid-right decision.
    """
    @spec intake_progress(map(), Ecto.UUID.t()) :: {:ok, participation()} | unavailable()
    defdelegate intake_progress(credentials, purchase_id), to: NewYou.Health.Assertions

    @doc """
    Internal TEST browser transport only. Return exact current original source
    and participation from the same locked owner observation. The source
    identity must remain server-side or inside an encrypted intent.
    """
    @spec intake_fixture_context(map(), Ecto.UUID.t()) ::
            {:ok, %{source: map(), participation: participation()}} | unavailable()
    defdelegate intake_fixture_context(credentials, purchase_id), to: NewYou.Health.Assertions

    @doc """
    Append or replay a synthetic intake event only when the encrypted browser
    intent's exact original source still matches current locked owner truth.
    This cannot substitute for current session, right or Privacy authority.
    """
    @spec record_bound_intake_assertion(map(), Ecto.UUID.t(), map(), intake_assertion_input()) ::
            {:ok, Ecto.UUID.t()} | unavailable()
    defdelegate record_bound_intake_assertion(credentials, purchase_id, source, input),
      to: NewYou.Health.Assertions,
      as: :record_bound_intake

    @doc """
    Return a minimized exact structured TEST Health evidence pin inside the
    caller's owning transaction, retaining original commercial, Account,
    session and Health-purpose locks. The opaque digest covers all accepted
    immutable structured lineage events, not only current surviving facts.
    Neither raw values nor event IDs cross this boundary. This is not clinical
    evidence sufficiency, Safety permission or an evaluator.
    """
    @spec locked_synthetic_safety_basis(map(), Ecto.UUID.t()) ::
            {:ok, %{source: map(), pin: map()}} | unavailable()
    defdelegate locked_synthetic_safety_basis(credentials, purchase_id),
      to: NewYou.Health.Assertions,
      as: :locked_safety_basis

    @doc """
    Erase all fictional assertions only inside the actual terminal Privacy
    transaction. This never changes another purpose or any paid right.
    """
    @spec erase_assertions_locked(Ecto.UUID.t()) :: :ok | unavailable()
    def erase_assertions_locked(id) do
      with :erase <- NewYou.Privacy.SyntheticSuppression.health_storage_status_locked(id),
           %Ash.BulkResult{status: :success} <-
             Assertion
             |> Ash.Query.filter(recipient_id == ^id)
             |> Ash.bulk_destroy(:erase, %{}, strategy: :atomic, authorize?: false) do
        :ok
      else
        _ -> {:error, :health_unavailable}
      end
    end
  end

  @doc """
  Supply the Health owner's empty-estate observation to Identity's existing
  reconciliation transaction. Identity serializes both Account locks against
  first writes; a retained assertion on either account refuses reconciliation.
  This read is not permission to apply an Identity decision.
  """
  @spec review_identity_reconciliation(Ecto.UUID.t(), Ecto.UUID.t()) ::
          {:ok, map()} | {:error, :health_scope_unavailable}
  def review_identity_reconciliation(candidate_id, canonical_id)
      when candidate_id != canonical_id do
    query =
      Ash.Query.filter(Assertion, recipient_id in ^[candidate_id, canonical_id])

    case Ash.exists(query, authorize?: false) do
      {:ok, false} ->
        {:ok,
         %{
           "candidate_id" => candidate_id,
           "canonical_id" => canonical_id,
           "policy" => "empty_health_scope",
           "commands" => []
         }}

      _ ->
        {:error, :health_scope_unavailable}
    end
  end

  def review_identity_reconciliation(_, _), do: {:error, :health_scope_unavailable}
end
