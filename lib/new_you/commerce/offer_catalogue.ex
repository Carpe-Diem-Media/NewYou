defmodule NewYou.Commerce.OfferCatalogue do
  @moduledoc """
  Commerce owns each once-off offer's priced terms, allocation and approval.
  Publishing a new version supersedes the preceding version in one transaction.
  S1 permits only qualified TEST configuration. An approved row here has no
  commercial activation outside that scope.
  """

  alias NewYou.Commerce.{AllocationApproval, OfferVersion, PricingDisclosure, PricingTerms}
  alias NewYou.Identity.Pricing
  require Ash.Query

  @type product :: :assessment | :plan | :bundle
  @type component :: :assessment | :plan
  @type allocation :: %{
          list_minor: pos_integer(),
          discount_minor: non_neg_integer(),
          amount_minor: pos_integer()
        }

  @type terms :: %{
          offer_id: Ecto.UUID.t(),
          product: product(),
          price_version: String.t(),
          currency: String.t(),
          amount_minor: pos_integer(),
          list_minor: pos_integer(),
          discount_minor: non_neg_integer(),
          promotion_version: String.t() | nil,
          allocation_version: String.t() | nil,
          components: %{optional(component()) => allocation()}
        }

  @typep decision :: {:ok, OfferVersion.t()} | {:error, atom()}

  @doc "Read current and historical synthetic offers after a fresh scoped access check."
  @spec history(map()) :: {:ok, [map()]} | {:error, atom()}
  def history(session) do
    protected(session, :read, nil, nil, Ecto.UUID.generate(), %{}, fn _authority ->
      with {:ok, offers} <-
             OfferVersion |> Ash.Query.sort(created_at: :desc) |> Ash.read(authorize?: false),
           {:ok, approvals} <- Ash.read(AllocationApproval, authorize?: false) do
        ids = Map.new(approvals, &{&1.offer_id, &1.id})
        {:ok, Enum.map(offers, &Map.put(&1, :pending_allocation_id, ids[&1.id]))}
      end
    end)
  end

  @doc "Create an immutable synthetic price and independent promotion and split identities."
  @spec draft(map(), map(), Ecto.UUID.t()) :: decision()
  def draft(session, input, request) do
    parsed = PricingTerms.parse(input)

    digest =
      :crypto.hash(:sha256, :erlang.term_to_binary(parsed, [:deterministic]))
      |> Base.encode16(case: :lower)

    protected(session, :draft, nil, nil, request, %{terms_digest: digest}, fn _authority ->
      with {:ok, terms} <- parsed do
        Ash.create(OfferVersion, PricingTerms.version(terms), action: :draft, authorize?: false)
      end
    end)
  end

  @doc "Approve only the exact immutable bundle allocation, without publishing it."
  @spec approve_allocation(map(), Ecto.UUID.t(), Ecto.UUID.t()) :: decision()
  def approve_allocation(session, id, request) do
    protected(session, :allocation_approve, id, nil, request, %{}, fn authority ->
      with {:ok, %{product: :bundle} = offer} <- pricing_draft(id),
           {:ok, nil} <- allocation(id),
           :ok <- revalidate(session, :allocation_approve, authority),
           {:ok, _} <-
             Ash.create(AllocationApproval, %{id: request, offer_id: id},
               action: :approve,
               authorize?: false
             ) do
        {:ok, offer}
      else
        {:error, :forbidden} = error -> error
        _ -> {:error, :stale}
      end
    end)
  end

  @doc "Publish an exact draft only against its observed predecessor. Never revive a terminal version."
  @spec publish(map(), Ecto.UUID.t(), Ecto.UUID.t() | nil, Ecto.UUID.t()) :: decision()
  def publish(session, id, expected, request) do
    protected(session, :approve, id, expected, request, %{}, fn authority ->
      with {:ok, draft} <- pricing_draft(id),
           {:ok, current} <- approved(draft.product, "FOR UPDATE"),
           true <- (current && current.id) == expected,
           {:ok, split} <- approved_split(draft),
           {:ok, disclosures} <- PricingDisclosure.approvals(draft),
           attrs = Map.merge(disclosures, %{approval_id: request, allocation_approval_id: split}),
           :ok <- revalidate(session, :approve, authority),
           %OfferVersion{} = offer <- publish(draft, current, attrs) do
        {:ok, offer}
      else
        {:error, reason} = error when reason in [:allocation_required, :forbidden] -> error
        _ -> {:error, :stale}
      end
    end)
  end

  @doc "End the selected active version without selecting a previous price."
  @spec withdraw(map(), Ecto.UUID.t(), Ecto.UUID.t()) :: decision()
  def withdraw(session, id, request) do
    protected(session, :withdraw, id, id, request, %{}, fn authority ->
      with {:ok, %{state: :approved} = offer} <- locked(id),
           :ok <- revalidate(session, :withdraw, authority),
           %OfferVersion{} = withdrawn <- withdraw_offer(offer, request) do
        {:ok, withdrawn}
      else
        {:error, :forbidden} = error -> error
        _ -> {:error, :stale}
      end
    end)
  end

  # Identity rows remain locked by Audit, but their deadlines can pass while
  # Commerce waits for the draft or its predecessor.
  defp revalidate(session, operation, authority) do
    case Pricing.authorize(session, operation, true) do
      {:ok, ^authority} -> :ok
      _ -> {:error, :forbidden}
    end
  end

  defp pricing_draft(id) do
    case locked(id) do
      {:ok, %{state: :draft, price_version: "pricing-" <> ^id}} = ok -> ok
      _ -> {:error, :stale}
    end
  end

  defp allocation(id) do
    AllocationApproval |> Ash.Query.filter(offer_id == ^id) |> Ash.read_one(authorize?: false)
  end

  defp approved_split(%{product: :bundle, id: id}) do
    case allocation(id) do
      {:ok, %AllocationApproval{id: approval}} -> {:ok, approval}
      _ -> {:error, :allocation_required}
    end
  end

  defp approved_split(_), do: {:ok, nil}

  defp protected(session, operation, target, expected, request, changes, effect) do
    NewYou.Repo.without_query_telemetry(fn ->
      authorize_and_run(session, operation, target, expected, request, changes, effect)
    end)
  end

  defp authorize_and_run(session, operation, target, expected, request, changes, effect) do
    case Pricing.authorize(session, operation) do
      {:ok, authority} ->
        NewYou.Audit.Pricing.run(
          authority,
          operation,
          target,
          expected,
          request,
          changes,
          fn -> effect.(authority) end,
          session
        )

      _ ->
        NewYou.Audit.Pricing.denied(operation, target, Pricing.authenticated_actor_id(session))
        {:error, :forbidden}
    end
  end

  @doc "Create one immutable draft from qualified TEST configuration. A used version identifier cannot be overwritten."
  @spec draft(term()) :: {:ok, OfferVersion.t()} | {:error, :offer_unavailable}
  def draft(evidence) do
    with {:ok, %{scope: :s1_offer_draft, terms: attrs}} <- verify(evidence),
         {:ok, offer} <- Ash.create(OfferVersion, attrs, action: :draft, authorize?: false) do
      {:ok, offer}
    else
      _ -> {:error, :offer_unavailable}
    end
  end

  @doc """
  Publish a specific immutable draft with distinct allocation approval for a
  bundle and disclosure approvals for EN and AF. On contention, retry the
  operation against the current catalogue. Lost acknowledgement can replay the
  same approval while the offer remains approved.
  """
  @spec approve(term()) :: {:ok, OfferVersion.t()} | {:error, :offer_unavailable}
  def approve(evidence) do
    with {:ok, %{scope: :s1_offer_approval, offer_id: id} = fields} <- verify(evidence),
         {:ok, %OfferVersion{product: product}} <- Ash.get(OfferVersion, id, authorize?: false),
         {:ok, %OfferVersion{} = offer} <-
           Ash.transact(OfferVersion, fn -> approve_locked(product, id, fields) end) do
      {:ok, offer}
    else
      _ -> {:error, :offer_unavailable}
    end
  end

  @doc "Withdraw an approved offer using qualified TEST evidence. Historical quotes retain their original terms."
  @spec withdraw(term()) :: {:ok, OfferVersion.t()} | {:error, :offer_unavailable}
  def withdraw(evidence) do
    with {:ok, %{scope: :s1_offer_withdrawal, offer_id: id, withdrawal_id: withdrawal}} <-
           verify(evidence),
         {:ok, %OfferVersion{} = offer} <-
           Ash.transact(OfferVersion, fn -> withdraw_locked(id, withdrawal) end) do
      {:ok, offer}
    else
      _ -> {:error, :offer_unavailable}
    end
  end

  @doc "Return currently effective, approved pricing for the requested product, without quote or actor data."
  @spec effective(product()) :: {:ok, terms()} | {:error, :offer_unavailable}
  def effective(product) when product in [:plan, :assessment, :bundle] do
    case current(product, nil) do
      {:ok, offer} -> {:ok, terms(offer)}
      error -> error
    end
  end

  def effective(_), do: {:error, :offer_unavailable}

  @doc false
  @spec current(product(), String.t() | nil) ::
          {:ok, OfferVersion.t()} | {:error, :offer_unavailable}
  def current(product, lock) do
    with {:ok, %OfferVersion{} = offer} <- approved(product, lock),
         true <- effective?(offer) do
      {:ok, offer}
    else
      _ -> {:error, :offer_unavailable}
    end
  end

  @doc false
  @spec effective?(OfferVersion.t()) :: boolean()
  def effective?(offer), do: effective?(offer, DateTime.utc_now())

  @doc false
  @spec effective?(OfferVersion.t(), DateTime.t()) :: boolean()
  def effective?(%OfferVersion{state: :approved} = offer, now) do
    DateTime.compare(offer.approved_at, now) != :gt and
      (is_nil(offer.expires_at) or DateTime.compare(offer.expires_at, now) == :gt)
  end

  def effective?(%OfferVersion{}, _), do: false

  @doc false
  @spec terms(OfferVersion.t()) :: terms()
  def terms(offer) do
    components =
      [
        assessment: {offer.assessment_list_minor, offer.assessment_discount_minor},
        plan: {offer.plan_list_minor, offer.plan_discount_minor}
      ]
      |> Map.new(fn {component, {list, discount}} ->
        {component, %{list_minor: list, discount_minor: discount, amount_minor: list - discount}}
      end)
      |> Map.reject(fn {_component, value} -> value.list_minor == 0 end)

    %{
      offer_id: offer.id,
      product: offer.product,
      price_version: offer.price_version,
      currency: offer.currency,
      amount_minor: offer.amount_minor,
      list_minor: offer.assessment_list_minor + offer.plan_list_minor,
      discount_minor: offer.assessment_discount_minor + offer.plan_discount_minor,
      promotion_version: offer.promotion_version,
      allocation_version: offer.allocation_version,
      components: components
    }
  end

  defp approve_locked(product, id, fields) do
    attrs =
      Map.take(fields, [
        :approval_id,
        :allocation_approval_id,
        :disclosure_en_id,
        :disclosure_af_id
      ])

    with {:ok, current} <- approved(product, "FOR UPDATE"),
         {:ok, %OfferVersion{} = candidate} <- locked(id) do
      publish(candidate, current, attrs)
    end
  end

  defp publish(%{state: :approved} = candidate, _current, attrs) do
    if Map.take(candidate, Map.keys(attrs)) == attrs,
      do: candidate,
      else: {:error, :offer_unavailable}
  end

  defp publish(%{state: :draft} = candidate, current, attrs) do
    with :ok <- supersede(current),
         {:ok, offer} <-
           Ash.update(candidate, Map.put(attrs, :approved_at, DateTime.utc_now()),
             action: :approve,
             authorize?: false
           ) do
      offer
    end
  end

  defp publish(_, _, _), do: {:error, :offer_unavailable}

  defp supersede(nil), do: :ok

  defp supersede(offer) do
    with {:ok, _} <- Ash.update(offer, %{}, action: :supersede, authorize?: false), do: :ok
  end

  defp withdraw_locked(id, withdrawal) do
    case locked(id) do
      {:ok, %{state: :withdrawn, withdrawal_id: ^withdrawal} = offer} ->
        offer

      {:ok, %{state: :approved} = offer} ->
        withdraw_offer(offer, withdrawal)

      _ ->
        {:error, :offer_unavailable}
    end
  end

  defp withdraw_offer(offer, withdrawal) do
    with {:ok, withdrawn} <-
           Ash.update(offer, %{withdrawal_id: withdrawal}, action: :withdraw, authorize?: false),
         do: withdrawn
  end

  defp locked(id) do
    OfferVersion
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.lock(:for_update)
    |> Ash.read_one(authorize?: false)
  end

  defp approved(product, lock) do
    OfferVersion
    |> Ash.Query.filter(product == ^product and state == :approved)
    |> Ash.Query.lock(lock)
    |> Ash.read_one(authorize?: false)
  end

  if Mix.env() == :dev do
    @doc "Install the exact operator-approved R399 DEV Plan for its authenticated payer."
    def prepare_development_plan(credentials) do
      result =
        NewYou.Repo.without_query_telemetry(fn ->
          Ash.transact(OfferVersion, fn -> prepare_development_plan_locked(credentials) end)
        end)

      case result do
        {:ok, %OfferVersion{} = offer} -> {:ok, terms(offer)}
        _ -> {:error, :offer_unavailable}
      end
    end

    defp prepare_development_plan_locked(credentials) do
      with {:ok, source} <- NewYou.Commerce.PaystackDevelopmentSource.authorize(credentials) do
        development_plan_locked(source)
      end
    end

    defp development_plan_locked(source) do
      id = source["offer_id"]

      attrs = %{
        id: id,
        product: :plan,
        price_version: "dev-paystack-" <> id,
        currency: "ZAR",
        amount_minor: 39_900,
        plan_list_minor: 39_900,
        plan_discount_minor: 0,
        assessment_list_minor: 0,
        assessment_discount_minor: 0
      }

      approvals = %{
        approval_id: source["approval_id"],
        disclosure_en_id: source["disclosure_en_id"],
        disclosure_af_id: source["disclosure_af_id"]
      }

      with {:ok, active} <- approved(:plan, "FOR UPDATE"),
           true <- is_nil(active) or active.id == id,
           {:ok, offer} <- development_draft(id, attrs),
           true <- Map.take(offer, Map.keys(attrs)) == attrs do
        publish(offer, active, approvals)
      else
        _ -> {:error, :offer_unavailable}
      end
    end

    defp development_draft(id, attrs) do
      case locked(id) do
        {:ok, nil} -> Ash.create(OfferVersion, attrs, action: :draft, authorize?: false)
        result -> result
      end
    end
  end

  if Mix.env() == :test do
    defp verify(evidence), do: NewYou.Proof.PlanPaymentObservation.verify(evidence)
  else
    defp verify(_), do: {:error, :offer_unavailable}
  end
end
