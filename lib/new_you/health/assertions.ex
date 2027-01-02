defmodule NewYou.Health.Assertions do
  @moduledoc false

  # This module has no runtime write or disclosure entry outside TEST.
  if Mix.env() == :test do
    alias NewYou.Health.{Assertion, IntakeCatalogue}
    require Ash.Query
    @unavailable {:error, :health_unavailable}
    @input_fields [:operation_id, :kind, :effective_at, :value, :parent_id]
    @fixture_history_limit 64
    @legacy_field IntakeCatalogue.legacy_field()
    @legacy_version IntakeCatalogue.legacy_version()
    @fixture_version IntakeCatalogue.fixture_version()
    @intake_fields @input_fields ++ [:field_key, :catalogue_version, :activation_id]
    @history_fields [:id, :kind, :origin, :value, :parent_id, :effective_at, :known_at, :version]

    def record(credentials, purchase, input) do
      with {:ok, input} <- validate(input) do
        authorized(credentials, purchase, fn source -> record_locked(source, input) end)
      end
    end

    def history(credentials, purchase) do
      authorized(credentials, purchase, fn source ->
        with {:ok, records} <-
               source_query(source)
               |> Ash.Query.filter(
                 field_key == @legacy_field and catalogue_version == @legacy_version
               )
               |> Ash.Query.sort(version: :asc)
               |> Ash.Query.limit(@fixture_history_limit + 1)
               |> Ash.read(authorize?: false),
             true <- length(records) <= @fixture_history_limit do
          Enum.map(records, &Map.take(&1, @history_fields))
        else
          _ -> @unavailable
        end
      end)
    end

    def record_intake(credentials, purchase, input) do
      with {:ok, input} <- validate_intake(input) do
        authorized(credentials, purchase, fn source -> record_locked(source, input) end)
      end
    end

    def intake_progress(credentials, purchase) do
      authorized(credentials, purchase, fn source ->
        with {:ok, records} <- intake_rows(source), do: IntakeCatalogue.project(records)
      end)
    end

    def intake_fixture_context(credentials, purchase) do
      authorized(credentials, purchase, fn source ->
        with {:ok, records} <- intake_rows(source) do
          %{source: source, participation: IntakeCatalogue.project(records)}
        end
      end)
    end

    def record_bound_intake(credentials, purchase, expected, input)
        when is_map(expected) and map_size(expected) == 4 do
      with {:ok, input} <- validate_intake(input) do
        authorized(credentials, purchase, fn
          ^expected -> record_locked(expected, input)
          _ -> @unavailable
        end)
      end
    end

    def record_bound_intake(_, _, _, _), do: @unavailable

    def locked_safety_basis(credentials, purchase) do
      if Ash.DataLayer.in_transaction?(Assertion) and uuid?(purchase),
        do: apply_locked(credentials, purchase, &safety_pin_locked/1),
        else: @unavailable
    end

    defp safety_pin_locked(%{recipient_id: recipient} = source) do
      with :allowed <-
             NewYou.Privacy.SyntheticSuppression.safety_preparation_status_locked(recipient),
           {:ok, [_ | _] = rows} <- intake_rows(source) do
        # Stable, domain-separated digest of opaque immutable event
        # identities and accepted versions, not low-entropy fact values.
        # W608's full accepted structured lineage includes corrections,
        # retractions, competing observations and activation epochs.
        lineage = Enum.map_join(rows, "\n", &"#{&1.version}:#{&1.id}")

        digest =
          :crypto.hash(:sha256, "newyou-synthetic-intake-basis-v1\n" <> lineage)
          |> Base.encode16(case: :lower)

        {:ok,
         %{
           source: source,
           pin: %{
             catalogue_version: @fixture_version,
             revision: List.last(rows).version,
             digest: digest
           }
         }}
      else
        _ -> @unavailable
      end
    end

    defp authorized(credentials, purchase, operation) do
      run = fn -> apply_locked(credentials, purchase, operation) end

      with true <- uuid?(purchase),
           {:ok, result} <-
             NewYou.Repo.without_query_telemetry(fn -> Ash.transact(Assertion, run) end) do
        {:ok, result}
      else
        _ -> @unavailable
      end
    end

    defp apply_locked(credentials, purchase, operation) do
      with {:ok, %{recipient_id: recipient} = source} <-
             NewYou.Entitlements.locked_health_storage_source(purchase),
           {:ok, %{account_id: ^recipient}} <-
             NewYou.Identity.authorize_canonical_session(credentials),
           :allowed <- NewYou.Privacy.SyntheticSuppression.health_storage_status_locked(recipient),
           {:ok, %{account_id: ^recipient}} <-
             NewYou.Identity.authorize_canonical_session(credentials) do
        operation.(source)
      else
        _ -> @unavailable
      end
    end

    defp validate(
           %{
             operation_id: operation,
             kind: kind,
             effective_at: %DateTime{calendar: Calendar.ISO} = effective
           } = input
         )
         when map_size(input) in 3..5 and not is_struct(input) do
      parent = Map.get(input, :parent_id)
      value = Map.get(input, :value)

      with [] <- Map.keys(input) -- @input_fields,
           true <- uuid?(operation),
           true <- valid_shape?(kind, parent, value),
           {:ok, effective} <- canonical_effective(effective) do
        {:ok,
         %{
           operation_id: operation,
           kind: kind,
           effective_at: effective,
           parent_id: parent,
           value: value,
           field_key: @legacy_field,
           catalogue_version: @legacy_version,
           activation_id: nil
         }}
      else
        _ -> @unavailable
      end
    rescue
      ArgumentError -> @unavailable
      FunctionClauseError -> @unavailable
    end

    defp validate(_), do: @unavailable

    defp validate_intake(
           %{
             operation_id: operation,
             kind: kind,
             field_key: field,
             catalogue_version: @fixture_version,
             effective_at: %DateTime{calendar: Calendar.ISO} = effective
           } = input
         )
         when map_size(input) in 5..8 and not is_struct(input) do
      parent = Map.get(input, :parent_id)
      value = Map.get(input, :value)
      activation = Map.get(input, :activation_id)

      with [] <- Map.keys(input) -- @intake_fields,
           true <- uuid?(operation),
           true <- field in IntakeCatalogue.fields(),
           true <- valid_intake_shape?(kind, field, parent, value),
           true <- activation_shape?(field, activation),
           {:ok, effective} <- canonical_effective(effective) do
        {:ok,
         %{
           operation_id: operation,
           kind: kind,
           effective_at: effective,
           parent_id: parent,
           value: value,
           field_key: field,
           catalogue_version: @fixture_version,
           activation_id: activation
         }}
      else
        _ -> @unavailable
      end
    rescue
      ArgumentError -> @unavailable
      FunctionClauseError -> @unavailable
    end

    defp validate_intake(_), do: @unavailable

    defp valid_intake_shape?(:observation, field, nil, value),
      do: IntakeCatalogue.allowed_value?(field, value)

    defp valid_intake_shape?(:correction, field, parent, value),
      do: uuid?(parent) and IntakeCatalogue.allowed_value?(field, value)

    defp valid_intake_shape?(:retraction, _, parent, nil), do: uuid?(parent)
    defp valid_intake_shape?(_, _, _, _), do: false

    defp activation_shape?(:conditional_detail, activation), do: uuid?(activation)
    defp activation_shape?(_, activation), do: is_nil(activation)

    defp canonical_effective(
           %DateTime{
             year: year,
             month: month,
             day: day,
             hour: hour,
             minute: minute,
             second: second,
             microsecond: microsecond,
             utc_offset: utc,
             std_offset: std
           } = effective
         )
         when year in 1..9999 and utc in -86_400..86_400 and std in -86_400..86_400 do
      with true <- Calendar.ISO.valid_date?(year, month, day),
           true <- Calendar.ISO.valid_time?(hour, minute, second, microsecond),
           {:ok, %DateTime{year: normalized_year} = normalized} <-
             DateTime.from_unix(DateTime.to_unix(effective, :microsecond), :microsecond),
           true <- normalized_year in 1..9999 do
        {:ok, normalized}
      else
        _ -> @unavailable
      end
    end

    defp canonical_effective(_), do: @unavailable

    defp valid_shape?(:observation, nil, value), do: value in [:fixture_a, :fixture_b]

    defp valid_shape?(:correction, parent, value),
      do: uuid?(parent) and value in [:fixture_a, :fixture_b]

    defp valid_shape?(:retraction, parent, nil), do: uuid?(parent)
    defp valid_shape?(_, _, _), do: false

    defp record_locked(%{recipient_id: recipient} = source, %{operation_id: operation} = input) do
      attrs = Map.merge(source, input)

      case Assertion
           |> Ash.Query.filter(recipient_id == ^recipient and operation_id == ^operation)
           |> Ash.read_one(authorize?: false) do
        {:ok, nil} -> append(source, attrs)
        {:ok, row} -> if equivalent?(row, attrs), do: row.id, else: @unavailable
        _ -> @unavailable
      end
    end

    defp equivalent?(row, attrs) do
      Enum.all?(attrs, fn
        {:effective_at, value} -> DateTime.compare(row.effective_at, value) == :eq
        {field, value} -> Map.fetch!(row, field) == value
      end)
    end

    # The canonical Account lock acquired by current Identity authorization
    # serializes subjects' acceptance versions and Identity review/apply.
    defp append(%{recipient_id: recipient} = source, attrs) do
      with :ok <- verify_activation(source, attrs),
           :ok <- verify_lineage(source, attrs),
           {:ok, count} <- Ash.count(source_query(source), authorize?: false),
           true <- count < @fixture_history_limit,
           {:ok, latest} <-
             Assertion
             |> Ash.Query.filter(recipient_id == ^recipient)
             |> Ash.Query.sort(version: :desc)
             |> Ash.Query.limit(1)
             |> Ash.read_one(authorize?: false),
           version <- if(latest, do: latest.version + 1, else: 1),
           {:ok, row} <-
             Ash.create(Assertion, Map.put(attrs, :version, version),
               action: :record,
               authorize?: false
             ) do
        row.id
      else
        _ -> @unavailable
      end
    end

    defp verify_activation(source, %{field_key: :conditional_detail, activation_id: activation}) do
      with {:ok, rows} <- intake_rows(source),
           ^activation <- IntakeCatalogue.activation_id(rows) do
        :ok
      else
        _ -> @unavailable
      end
    end

    defp verify_activation(_, %{activation_id: nil}), do: :ok

    defp verify_lineage(_, %{kind: :observation, parent_id: nil}), do: :ok

    defp verify_lineage(source, %{
           parent_id: parent,
           field_key: field,
           catalogue_version: catalogue,
           activation_id: activation
         }) do
      with {:ok, %Assertion{kind: kind}} when kind != :retraction <-
             source
             |> source_query()
             |> Ash.Query.filter(
               id == ^parent and field_key == ^field and catalogue_version == ^catalogue
             )
             |> matching_activation(activation)
             |> Ash.read_one(authorize?: false),
           {:ok, false} <-
             Assertion
             |> Ash.Query.filter(parent_id == ^parent)
             |> Ash.exists(authorize?: false) do
        :ok
      else
        _ -> @unavailable
      end
    end

    defp matching_activation(query, nil), do: Ash.Query.filter(query, is_nil(activation_id))
    defp matching_activation(query, id), do: Ash.Query.filter(query, activation_id == ^id)

    defp intake_rows(source) do
      with {:ok, rows} <-
             source_query(source)
             |> Ash.Query.filter(catalogue_version == @fixture_version)
             |> Ash.Query.sort(version: :asc)
             |> Ash.Query.limit(@fixture_history_limit + 1)
             |> Ash.read(authorize?: false),
           true <- length(rows) <= @fixture_history_limit do
        {:ok, rows}
      else
        _ -> @unavailable
      end
    end

    defp source_query(%{
           recipient_id: recipient,
           purchase_id: purchase,
           right_id: right,
           payment_id: payment
         }) do
      Ash.Query.filter(
        Assertion,
        recipient_id == ^recipient and purchase_id == ^purchase and right_id == ^right and
          payment_id == ^payment
      )
    end

    defp uuid?(value),
      do: is_binary(value) and byte_size(value) == 36 and Ecto.UUID.cast(value) == {:ok, value}
  end
end
