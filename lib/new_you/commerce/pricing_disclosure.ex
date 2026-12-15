defmodule NewYou.Commerce.PricingDisclosure do
  @moduledoc """
  Binds the approved provider-disabled synthetic pricing templates to immutable
  Commerce terms. These identities do not grant production publication authority.
  """

  alias NewYou.Commerce.{OfferCatalogue, OfferVersion}

  @candidate_digest "0df711340a0daffc0a59dd0805d7730982ffa66323db4dce74f1bbf15dce6068"
  @candidate Path.expand(
               "../../../docs/delivery/content-evidence/copy/evidence/FP002_PRICING_DISCLOSURE_CANDIDATE_v0.1.0.md",
               __DIR__
             )
  @external_resource @candidate
  if Base.encode16(:crypto.hash(:sha256, File.read!(@candidate)), case: :lower) !=
       @candidate_digest do
    raise "Pricing disclosure candidate digest mismatch"
  end

  @approval Path.expand(
              "../../../docs/delivery/content-evidence/copy/evidence/FP002_PRICING_DISCLOSURE_APPROVED_v0.1.0.json",
              __DIR__
            )
  @external_resource @approval
  if Base.encode16(:crypto.hash(:sha256, File.read!(@approval)), case: :lower) !=
       "e4c296456fb48f5b385305f035edb3aa758ec5cf7199475d12ec7ed212d55847" do
    raise "Pricing disclosure approval digest mismatch"
  end

  @keys ~w(offer_id product price_version currency amount_minor list_minor discount_minor promotion_version allocation_version components)a

  @doc """
  Returns distinct locale identities for valid exact synthetic terms. The
  caller must separately authorize publication and verify offer availability.
  """
  @spec approvals(map()) ::
          {:ok, %{disclosure_en_id: Ecto.UUID.t(), disclosure_af_id: Ecto.UUID.t()}}
          | {:error, :invalid_disclosure_terms}
  def approvals(%OfferVersion{} = offer), do: approvals(OfferCatalogue.terms(offer))

  def approvals(offer) when is_map(offer) do
    terms = Map.take(offer, @keys)

    if map_size(terms) == length(@keys) and valid?(terms) do
      {:ok, %{disclosure_en_id: id(terms, :en), disclosure_af_id: id(terms, :af)}}
    else
      {:error, :invalid_disclosure_terms}
    end
  end

  def approvals(_), do: {:error, :invalid_disclosure_terms}

  defp valid?(
         %{
           offer_id: id,
           product: product,
           price_version: version,
           currency: "ZAR",
           promotion_version: promotion,
           allocation_version: allocation,
           components: components
         } = terms
       )
       when product in [:assessment, :plan, :bundle] and is_binary(version) and
              byte_size(version) > 0 and is_map(components) do
    match?({:ok, _}, Ecto.UUID.cast(id)) and
      versioned?(product, allocation, promotion, terms.discount_minor) and
      reconciled?(product, components, terms)
  end

  defp valid?(_), do: false

  defp versioned?(:bundle, allocation, promotion, discount),
    do: present?(allocation) and present?(promotion) and discount > 0

  defp versioned?(_, nil, nil, 0), do: true
  defp versioned?(_, nil, promotion, discount), do: present?(promotion) and discount > 0
  defp versioned?(_, _, _, _), do: false

  defp present?(id), do: is_binary(id) and id != ""

  defp reconciled?(product, components, terms) do
    expected = if product == :bundle, do: [:assessment, :plan], else: [product]
    parts = Map.values(components)

    Enum.sort(Map.keys(components)) == expected and
      Enum.all?(parts, &valid_component?/1) and
      Enum.sum_by(parts, & &1.amount_minor) == terms.amount_minor and
      Enum.sum_by(parts, & &1.list_minor) == terms.list_minor and
      Enum.sum_by(parts, & &1.discount_minor) == terms.discount_minor
  end

  defp valid_component?(%{list_minor: list, discount_minor: discount, amount_minor: amount})
       when is_integer(list) and list > 0 and is_integer(discount) and discount >= 0 and
              is_integer(amount) and amount > 0,
       do: list - discount == amount

  defp valid_component?(_), do: false

  defp id(terms, locale) do
    hash =
      :crypto.hash(
        :sha256,
        :erlang.term_to_binary({@candidate_digest, locale, terms}, [:deterministic])
      )

    {:ok, id} = Ecto.UUID.load(binary_part(hash, 0, 16))
    id
  end
end
