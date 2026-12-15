if Mix.env() == :test do
  defmodule NewYouWeb.CheckoutCopy do
    @moduledoc false

    @directory Path.expand("../../docs/delivery/content-evidence/copy/evidence", __DIR__)
    @packet Path.join(@directory, "FP002_S2_CHECKOUT_BROWSER_COPY_APPROVED_v0.2.0.json")
    @external_resource @packet
    @bytes File.read!(@packet)
    @digest "05bd083893e90ada04611ebcabb102ad61e00472a88c3becba430c0863c32bd9"
    if Base.encode16(:crypto.hash(:sha256, @bytes), case: :lower) != @digest do
      raise "Checkout copy approval digest mismatch"
    end

    @approval Jason.decode!(@bytes)
    @reuse @approval["scoped_product_copy_reuse"]
    @owner_packet Path.join(@directory, @reuse["filename"])
    @external_resource @owner_packet
    @owner_bytes File.read!(@owner_packet)
    if Base.encode16(:crypto.hash(:sha256, @owner_bytes), case: :lower) != @reuse["sha256"] do
      raise "Product copy approval digest mismatch"
    end

    @source Jason.decode!(@owner_bytes)["source"]
    @source_path Path.expand(@source["repository_path"], Path.expand("../..", __DIR__))
    @external_resource @source_path
    @source_bytes File.read!(@source_path)
    if Base.encode16(:crypto.hash(:sha256, @source_bytes), case: :lower) != @source["sha256"] do
      raise "Product copy source digest mismatch"
    end

    @product_rows Map.new(Jason.decode!(@source_bytes)["copy_items"], &{&1["key"], &1})
    @approved_rows (for row <- @approval["checkout_copy_items"] ++ @reuse["copy_items"],
                        locale <- ["en", "af"],
                        into: %{} do
                      key = row["key"]
                      value = row[locale] || Map.fetch!(@product_rows, key)[locale]["text"]

                      if Base.encode16(:crypto.hash(:sha256, value), case: :lower) !=
                           row[locale <> "_sha256"] do
                        raise "Checkout locale digest mismatch for #{key}"
                      end

                      {{key, locale}, value}
                    end)

    @refund_packet Path.join(@directory, "FP002_REFUND_HISTORY_BROWSER_COPY_APPROVED_v0.1.0.json")
    @external_resource @refund_packet
    @refund_bytes File.read!(@refund_packet)
    @refund_digest "06c7f46da5106752ebe5d801735e5785fe307a6328ed22504e37e30d6326623f"
    if Base.encode16(:crypto.hash(:sha256, @refund_bytes), case: :lower) != @refund_digest do
      raise "Refund copy approval digest mismatch"
    end

    @refund_keys ~w(commerce.refund.history.title commerce.refund.assessment.owed commerce.refund.plan.owed commerce.refund.assessment.processed commerce.refund.plan.processed commerce.refund.history.unavailable)
    @refund_items Jason.decode!(@refund_bytes)["refund_history_copy_items"]
    if Enum.sort(Enum.map(@refund_items, & &1["key"])) != Enum.sort(@refund_keys) do
      raise "Refund copy keys mismatch"
    end

    @refund_rows (for row <- @refund_items, locale <- ["en", "af"], into: %{} do
                    key = row["key"]
                    value = row[locale]
                    tokens = Regex.scan(~r/\{\{([a-z_]+)\}\}/, value) |> Enum.map(&List.last/1)

                    expected =
                      if key in [
                           "commerce.refund.history.title",
                           "commerce.refund.history.unavailable"
                         ], do: [], else: ["refund_amount"]

                    if row["tokens"] != expected or tokens != expected or
                         Base.encode16(:crypto.hash(:sha256, value), case: :lower) !=
                           row[locale <> "_sha256"] or
                         (Map.has_key?(@approved_rows, {key, locale}) or
                            Map.has_key?(@product_rows, key)) do
                      raise "Invalid refund copy for #{key} #{locale}"
                    end

                    {{key, locale}, value}
                  end)
    @approved_rows Map.merge(@approved_rows, @refund_rows)

    @scope @approval["synthetic_proof_scope"]
    @currency @scope["currency"]
    @prices %{
      assessment: @scope["assessment_minor"],
      plan: @scope["plan_minor"],
      bundle: @scope["bundle_minor"]
    }
    @allocation @scope["allocation_minor"]

    @doc false
    def eligible_offer?(%{price_version: "pricing-" <> _} = terms) do
      match?({:ok, _}, NewYou.Commerce.PricingDisclosure.approvals(terms))
    end

    def eligible_offer?(%{
          currency: @currency,
          product: product,
          amount_minor: amount,
          discount_minor: discount,
          components: components
        }) do
      case product do
        :bundle ->
          amount == @prices.bundle and discount == @scope["saving_minor"] and
            components == %{
              assessment: component(:assessment, @allocation["assessment"]),
              plan: component(:plan, @allocation["plan"])
            }

        product when product in [:assessment, :plan] ->
          amount == @prices[product] and discount == 0 and
            components == %{product => component(product, amount)}

        _ ->
          false
      end
    end

    def eligible_offer?(_), do: false

    defp component(product, amount) do
      %{
        amount_minor: amount,
        list_minor: @prices[product],
        discount_minor: @prices[product] - amount
      }
    end

    @doc false
    def eligible_accepted?(%{language: language} = terms, locale)
        when language in [:en, :af] and locale in ["en", "af"] do
      eligible_offer?(terms) and eligible_disclosure?(terms, Atom.to_string(language))
    end

    def eligible_accepted?(_, _), do: false

    @doc false
    def disclosure_id(product, locale)
        when product in [:assessment, :plan, :bundle] and locale in ["en", "af"] do
      bytes = :crypto.hash(:sha256, "#{@digest}:#{product}:#{locale}")
      {:ok, id} = Ecto.UUID.load(binary_part(bytes, 0, 16))
      id
    end

    @doc false
    def eligible_disclosure?(
          %{price_version: "pricing-" <> _, disclosure_id: id, language: language} = terms,
          locale
        )
        when language in [:en, :af] and locale in ["en", "af"] do
      with true <- Atom.to_string(language) == locale,
           {:ok, approvals} <- NewYou.Commerce.PricingDisclosure.approvals(terms) do
        id ==
          Map.fetch!(
            approvals,
            if(language == :en, do: :disclosure_en_id, else: :disclosure_af_id)
          )
      else
        _ -> false
      end
    end

    def eligible_disclosure?(
          %{price_version: "pricing-" <> _, disclosure_en_id: en, disclosure_af_id: af} = terms,
          locale
        )
        when locale in ["en", "af"] do
      case NewYou.Commerce.PricingDisclosure.approvals(terms) do
        {:ok, %{disclosure_en_id: ^en, disclosure_af_id: ^af}} -> true
        _ -> false
      end
    end

    def eligible_disclosure?(%{product: product, disclosure_id: id, language: language}, locale)
        when product in [:assessment, :plan, :bundle] and locale in ["en", "af"] do
      Atom.to_string(language) == locale and disclosure_id(product, locale) == id
    end

    def eligible_disclosure?(
          %{product: product, disclosure_en_id: en, disclosure_af_id: af},
          locale
        )
        when product in [:assessment, :plan, :bundle] and locale in ["en", "af"] do
      actual = if locale == "en", do: en, else: af
      disclosure_id(product, locale) == actual
    end

    def eligible_disclosure?(_, _), do: false

    @doc false
    def amount(minor, locale) when is_integer(minor) and minor >= 0 and locale in ["en", "af"] do
      separator = if locale == "af", do: ",", else: "."
      fractional = minor |> rem(100) |> Integer.to_string() |> String.pad_leading(2, "0")
      "#{@currency} #{div(minor, 100)}#{separator}#{fractional}"
    end

    @tokens ~r/\{\{([a-z_]+)\}\}/

    @doc false
    def fetch(key, locale, tokens \\ %{}) do
      with {:ok, value} <- Map.fetch(@approved_rows, {key, locale}),
           expected <- Enum.map(Regex.scan(@tokens, value), fn [_, token] -> token end),
           true <- MapSet.new(expected) == MapSet.new(Map.keys(tokens)),
           true <- Enum.all?(Map.values(tokens), &(is_binary(&1) and &1 != "")) do
        {:ok, Regex.replace(@tokens, value, fn _, token -> Map.fetch!(tokens, token) end)}
      else
        _ -> :error
      end
    end
  end
end
