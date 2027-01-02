defmodule NewYou.Safety do
  @moduledoc """
  Owns an isolated synthetic TEST evidence-basis receipt, not a clinical
  evaluator. Exact currentness of immutable Health lineage can be established
  independently of eventual approved decision rules; no clinical outcome or
  positive eligibility/admission is implemented here.
  """
  use Ash.Domain, otp_app: :new_you

  alias NewYou.Safety.EvidenceBasis
  require Ash.Query

  resources do
    resource EvidenceBasis
  end

  @type pin :: %{catalogue_version: :fixture_v1, revision: pos_integer(), digest: String.t()}
  @type unavailable :: {:error, :safety_unavailable}

  if Mix.env() == :test do
    @doc """
    Observe the current opaque nonempty structured TEST Health evidence pin
    for the exact original source, current recipient and both independent
    purposes. No raw Health values or record IDs are returned.
    """
    @spec basis_candidate(map(), Ecto.UUID.t()) :: {:ok, pin()} | unavailable()
    defdelegate basis_candidate(credentials, purchase), to: NewYou.Safety.Bases

    @doc """
    Retain or acknowledge exactly one immutable receipt for this basis. A new
    stale pin denies. An exact stored historical receipt may be acknowledged
    under current source and both purposes, but never becomes current again.
    """
    @spec retain_basis(map(), Ecto.UUID.t(), pin()) ::
            {:ok,
             %{receipt_id: Ecto.UUID.t(), status: :current | :historical, evaluator: :unavailable}}
            | unavailable()
    defdelegate retain_basis(credentials, purchase, pin), to: NewYou.Safety.Bases

    @doc """
    Resolve a retained receipt only against a freshly locked exact Health
    basis. A matching receipt means current evidence, not clinical sufficiency;
    the evaluator remains unavailable and grants no admission.
    """
    @spec current_basis(map(), Ecto.UUID.t()) ::
            {:ok, %{receipt_id: Ecto.UUID.t(), status: :current, evaluator: :unavailable}}
            | unavailable()
    defdelegate current_basis(credentials, purchase), to: NewYou.Safety.Bases

    @doc "Erase synthetic Safety receipts only within terminal Privacy disposition."
    @spec erase_bases_locked(Ecto.UUID.t()) :: :ok | unavailable()
    def erase_bases_locked(id) do
      with :erase <- NewYou.Privacy.SyntheticSuppression.safety_preparation_status_locked(id),
           %Ash.BulkResult{status: :success} <-
             EvidenceBasis
             |> Ash.Query.filter(recipient_id == ^id)
             |> Ash.bulk_destroy(:erase, %{}, strategy: :atomic, authorize?: false) do
        :ok
      else
        _ -> {:error, :safety_unavailable}
      end
    end
  end

  @doc """
  Supply the existing Identity reconciliation transaction with an empty owner
  observation only. Any retained Safety receipt on either account refuses
  reconciliation; sorted Account locks serialize review and new retention.
  """
  @spec review_identity_reconciliation(Ecto.UUID.t(), Ecto.UUID.t()) ::
          {:ok, map()} | {:error, :safety_scope_unavailable}
  def review_identity_reconciliation(candidate, canonical) when candidate != canonical do
    query = Ash.Query.filter(EvidenceBasis, recipient_id in ^[candidate, canonical])

    case Ash.exists(query, authorize?: false) do
      {:ok, false} ->
        {:ok,
         %{
           "candidate_id" => candidate,
           "canonical_id" => canonical,
           "policy" => "empty_safety_scope",
           "commands" => []
         }}

      _ ->
        {:error, :safety_scope_unavailable}
    end
  end

  def review_identity_reconciliation(_, _), do: {:error, :safety_scope_unavailable}
end
