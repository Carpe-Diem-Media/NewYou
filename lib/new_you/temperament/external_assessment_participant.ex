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
    Match the actual owning right and published candidate to the exact local
    recipient receipt. The caller must hold original purchase and publication
    authority locks and recheck Identity/Privacy before any effect.
    """
    @spec allowed?(term(), term(), term(), term()) :: boolean()
    def allowed?(
          %{id: id, author_id: author, version: version, digest: digest, subject: subject},
          %{id: id, version: version, digest: digest} = binding,
          %{
            id: right,
            recipient_id: recipient,
            purchase_id: purchase,
            payment_id: payment,
            component: :assessment,
            state: :held_unconsumed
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

    def allowed?(_, _, _, _), do: false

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
