defmodule NewYou.Temperament.Declarations do
  @moduledoc false

  alias NewYou.Temperament.{CurrentProfileSelection, Declaration, ProfileSelection}
  require Ash.Query

  @unavailable {:error, :profile_unavailable}
  @colours [:red, :yellow, :green, :blue]

  def declare(
        credentials,
        purchase,
        %{operation_id: op, origin: origin, primary: primary} = input
      )
      when map_size(input) <= 4 and origin in [:self_reported, :book_derived] and
             primary in @colours do
    secondary = Map.get(input, :secondary)

    if uuid?(op) and (map_size(input) == 3 or Map.has_key?(input, :secondary)) and
         (is_nil(secondary) or (secondary in @colours and secondary != primary)) do
      attrs = input |> Map.put(:secondary, secondary) |> Map.put(:purchase_id, purchase)
      authorized(credentials, purchase, fn recipient, _ -> declare_for(recipient, attrs) end)
    else
      @unavailable
    end
  end

  def declare(_, _, _), do: @unavailable

  defp declare_for(recipient, attrs) do
    with {:ok, row} <- append(Declaration, :declare, Map.put(attrs, :recipient_id, recipient)),
         do: row.id
  end

  def select_profile(credentials, purchase, id, operation) do
    if uuid?(id) and uuid?(operation),
      do:
        authorized(credentials, purchase, fn recipient, _ ->
          select_for(recipient, purchase, id, operation)
        end),
      else: @unavailable
  end

  defp select_for(recipient, purchase, id, operation) do
    attrs = %{recipient_id: recipient, operation_id: operation, declaration_id: id}

    with {:ok, %Declaration{}} <- owned(recipient, purchase, id),
         {:ok, _} <- append(ProfileSelection, :select_profile, attrs) do
      id
    else
      _ -> @unavailable
    end
  end

  def declaration_journey(credentials, purchase) do
    authorized(credentials, purchase, fn recipient, product ->
      with {:ok, current} <- current_profile(recipient, purchase),
           {:ok, saved} <- saved_profile(recipient, purchase, current) do
        %{product: product, current: current, saved: profile(saved)}
      else
        _ -> @unavailable
      end
    end)
  end

  def selected_profile(credentials, purchase) do
    authorized(credentials, purchase, fn recipient, _ ->
      case current_profile(recipient, purchase) do
        {:ok, %{} = current} -> current
        _ -> @unavailable
      end
    end)
  end

  # Resolve the global winner first. A different source never reveals an
  # earlier selection as current, even when that source remains exercisable.
  defp current_profile(recipient, purchase) do
    case current_choice(recipient) do
      {:ok, nil} ->
        {:ok, nil}

      {:ok, %ProfileSelection{choice_kind: kind} = choice} when kind in [:legacy, :keep] ->
        with {:ok, %Declaration{} = row} <- owned(recipient, purchase, choice.declaration_id),
             do: {:ok, profile(row)}

      _ ->
        @unavailable
    end
  end

  defp current_choice(recipient) do
    with {:ok, current} <-
           Ash.get(CurrentProfileSelection, recipient, authorize?: false, error?: false) do
      case current do
        nil -> {:ok, nil}
        %{selection_id: id} -> Ash.get(ProfileSelection, id, authorize?: false)
      end
    end
  end

  defp saved_profile(recipient, purchase, current) do
    query = Ash.Query.filter(Declaration, recipient_id == ^recipient and purchase_id == ^purchase)
    if current, do: latest(Ash.Query.filter(query, id != ^current.id)), else: latest(query)
  end

  defp latest(query) do
    query |> Ash.Query.sort(id: :desc) |> Ash.Query.limit(1) |> Ash.read_one(authorize?: false)
  end

  defp profile(nil), do: nil
  defp profile(row), do: Map.take(row, [:id, :origin, :primary, :secondary])

  defp owned(recipient, purchase, id) do
    Declaration
    |> Ash.Query.filter(id == ^id and recipient_id == ^recipient and purchase_id == ^purchase)
    |> Ash.read_one(authorize?: false)
  end

  defp append(resource, action, %{recipient_id: recipient, operation_id: op} = attrs) do
    query = Ash.Query.filter(resource, recipient_id == ^recipient and operation_id == ^op)

    case Ash.read_one(query, authorize?: false) do
      {:ok, nil} -> Ash.create(resource, attrs, action: action, authorize?: false)
      {:ok, row} -> if replay_matches?(row, action, attrs), do: {:ok, row}, else: @unavailable
      _ -> @unavailable
    end
  end

  defp replay_matches?(%ProfileSelection{choice_kind: kind}, :select_profile, _)
       when kind != :legacy, do: false

  defp replay_matches?(row, _, attrs), do: Map.take(row, Map.keys(attrs)) == attrs

  # Only the isolated TEST adapter has an approved source and purpose.
  if Mix.env() == :test do
    alias NewYou.Temperament.ProfileChoiceBinding

    @doc "Read the eligible explicit neutral TEST offer or exact current selected source."
    def profile_choice(credentials, purchase, delivery),
      do: choice_transaction(credentials, purchase, delivery, :offer)

    @doc "Deliberately confirm an eligible current neutral TEST offer or keep its declared incumbent."
    def confirm_profile_choice(
          credentials,
          purchase,
          delivery,
          %{operation_id: op, incumbent_ref: incumbent, choice: choice} = input
        )
        when map_size(input) == 3 and choice in [:digital, :keep] and is_integer(incumbent) and
               incumbent > 0 and incumbent <= 9_223_372_036_854_775_807 do
      if uuid?(op),
        do: choice_transaction(credentials, purchase, delivery, {:confirm, input}),
        else: @unavailable
    end

    def confirm_profile_choice(_, _, _, _), do: @unavailable

    defp choice_transaction(credentials, purchase, delivery, operation) do
      if not Ash.DataLayer.in_transaction?(Declaration) and uuid?(purchase) and uuid?(delivery) do
        transact_choice(credentials, purchase, delivery, operation)
      else
        @unavailable
      end
    end

    defp transact_choice(credentials, purchase, delivery, operation) do
      run = fn -> choice_locked(credentials, purchase, delivery, operation) end

      case NewYou.Repo.without_query_telemetry(fn -> Ash.transact(Declaration, run) end) do
        {:ok, %{} = projection} -> {:ok, projection}
        _ -> @unavailable
      end
    end

    defp choice_locked(credentials, purchase, delivery, operation) do
      with {:ok, recipient} <-
             NewYou.Temperament.Attempts.profile_choice_authority_locked(
               credentials,
               purchase,
               delivery
             ),
           %{} = projection <- apply_choice(operation, recipient, purchase, delivery),
           :ok <- choice_checkpoint(operation),
           {:ok, ^recipient} <-
             NewYou.Temperament.Attempts.profile_choice_authority_locked(
               credentials,
               purchase,
               delivery
             ) do
        projection
      else
        _ -> @unavailable
      end
    end

    defp choice_checkpoint(:offer), do: :ok

    defp choice_checkpoint({:confirm, _}) do
      :telemetry.execute([:new_you, :temperament, :profile_choice, :checkpoint], %{count: 1}, %{
        stage: :before_current_recheck
      })
    end

    defp apply_choice(:offer, recipient, purchase, delivery) do
      case current_choice(recipient) do
        {:ok, %ProfileSelection{} = current} ->
          choice_projection(current, recipient, purchase, delivery)

        _ ->
          @unavailable
      end
    end

    defp apply_choice({:confirm, %{operation_id: op} = input}, recipient, purchase, delivery) do
      with {:ok, %ProfileSelection{} = current} <- current_choice(recipient),
           {:ok, prior} <- selection_operation(recipient, op) do
        case prior do
          nil ->
            establish_choice(current, recipient, purchase, delivery, input)

          %ProfileSelection{} = row ->
            replay_choice(row, current, recipient, purchase, delivery, input)
        end
      else
        _ -> @unavailable
      end
    end

    defp selection_operation(recipient, op) do
      ProfileSelection
      |> Ash.Query.filter(recipient_id == ^recipient and operation_id == ^op)
      |> Ash.read_one(authorize?: false)
    end

    defp establish_choice(
           %{id: incumbent_id, choice_kind: :legacy, declaration_id: declaration_id},
           recipient,
           purchase,
           delivery,
           %{incumbent_ref: incumbent_id, choice: kind, operation_id: op}
         ) do
      with {:ok, %Declaration{}} <- owned(recipient, purchase, declaration_id),
           attrs <- choice_attrs(kind, recipient, declaration_id, delivery, op),
           {:ok, row} <- append(ProfileSelection, :confirm_profile, attrs),
           {:ok, _} <-
             Ash.create(
               ProfileChoiceBinding,
               %{
                 selection_id: row.id,
                 incumbent_id: incumbent_id,
                 offer_id: delivery,
                 recipient_id: recipient
               },
               action: :bind,
               authorize?: false
             ),
           {:ok, %ProfileSelection{id: id} = current} when id == row.id <-
             current_choice(recipient) do
        choice_projection(current, recipient, purchase, delivery)
      else
        _ -> @unavailable
      end
    end

    defp establish_choice(_, _, _, _, _), do: @unavailable

    defp choice_attrs(:digital, recipient, _, delivery, op),
      do: %{
        recipient_id: recipient,
        operation_id: op,
        choice_kind: :digital,
        declaration_id: nil,
        availability_id: delivery
      }

    defp choice_attrs(:keep, recipient, declaration, _, op),
      do: %{
        recipient_id: recipient,
        operation_id: op,
        choice_kind: :keep,
        declaration_id: declaration,
        availability_id: nil
      }

    defp replay_choice(
           %ProfileSelection{id: id, choice_kind: kind} = row,
           %ProfileSelection{id: id},
           recipient,
           purchase,
           delivery,
           %{incumbent_ref: incumbent, choice: kind}
         )
         when kind in [:digital, :keep] do
      with {:ok,
            %ProfileChoiceBinding{
              recipient_id: ^recipient,
              incumbent_id: ^incumbent,
              offer_id: ^delivery
            }} <-
             Ash.get(ProfileChoiceBinding, id, authorize?: false),
           {:ok,
            %ProfileSelection{
              recipient_id: ^recipient,
              choice_kind: :legacy,
              declaration_id: declared
            }} <-
             Ash.get(ProfileSelection, incumbent, authorize?: false),
           {:ok, %Declaration{}} <- owned(recipient, purchase, declared) do
        choice_projection(row, recipient, purchase, delivery)
      else
        _ -> @unavailable
      end
    end

    defp replay_choice(_, _, _, _, _, _), do: @unavailable

    defp choice_projection(
           %ProfileSelection{
             id: id,
             recipient_id: recipient,
             choice_kind: kind,
             declaration_id: declared
           },
           recipient,
           purchase,
           delivery
         )
         when kind in [:legacy, :keep] do
      case owned(recipient, purchase, declared) do
        {:ok, %Declaration{} = row} ->
          projection = %{
            selection_ref: id,
            source: :declared,
            declaration: profile(row),
            delivery_ref: delivery
          }

          choice_recommendation(kind, projection)

        _ ->
          @unavailable
      end
    end

    defp choice_projection(
           %ProfileSelection{
             id: id,
             recipient_id: recipient,
             choice_kind: :digital,
             availability_id: delivery
           },
           recipient,
           _,
           delivery
         ),
         do: %{selection_ref: id, source: :digital, delivery_ref: delivery}

    defp choice_projection(_, _, _, _), do: @unavailable

    defp choice_recommendation(:legacy, projection),
      do: Map.put(projection, :recommendation, :digital_recorded_provenance)

    defp choice_recommendation(:keep, projection), do: projection

    defp authorized(credentials, purchase, operation) do
      run = fn -> apply_locked(credentials, purchase, operation) end

      with true <- uuid?(purchase),
           {:ok, result} <-
             NewYou.Repo.without_query_telemetry(fn ->
               Ash.transact(Declaration, run)
             end) do
        {:ok, result}
      else
        _ -> @unavailable
      end
    end

    defp apply_locked(credentials, purchase, operation) do
      with {:ok, {recipient, product}} <- NewYou.Entitlements.locked_declaration_source(purchase),
           {:ok, %{account_id: ^recipient}} <-
             NewYou.Identity.authorize_canonical_session(credentials),
           :allowed <- NewYou.Privacy.SyntheticSuppression.declaration_status_locked(recipient),
           # The session or token can expire while we wait for the Privacy lock.
           {:ok, %{account_id: ^recipient}} <-
             NewYou.Identity.authorize_canonical_session(credentials) do
        operation.(recipient, product)
      else
        _ -> @unavailable
      end
    end
  else
    defp authorized(_, _, _), do: @unavailable
  end

  defp uuid?(value),
    do: is_binary(value) and byte_size(value) == 36 and Ecto.UUID.cast(value) == {:ok, value}
end
