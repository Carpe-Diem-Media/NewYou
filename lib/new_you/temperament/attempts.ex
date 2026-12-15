if Mix.env() == :test do
  defmodule NewYou.Temperament.Attempts do
    @moduledoc false
    alias NewYou.{Identity, Entitlements, Temperament, Repo}
    alias NewYou.Temperament.{Attempt, Publications}
    alias NewYou.Privacy.SyntheticSuppression
    require Ash.Query
    @denied {:error, :unavailable}

    def start_attempt(
          credentials,
          %{
            purchase_id: purchase,
            operation_id: op,
            author_id: author,
            locale: locale,
            binding: binding
          } = request
        )
        when map_size(request) == 5 and locale in ["en", "af"] and is_map(binding) and
               map_size(binding) == 4 do
      with true <- bounded?(credentials, binding),
           true <- Enum.all?([purchase, op, author], &uuid?/1) do
        transaction(fn -> start_locked(credentials, request) end)
      else
        _ -> @denied
      end
    end

    def start_attempt(_, _), do: @denied
    def attempt_status(credentials, id), do: current(id, {:status, credentials})
    def inbox(credentials, id), do: current(id, {:inbox, credentials})
    def post(id), do: current(id, :post)

    # A page cursor lets the TEST dispatcher advance past an unavailable
    # source without losing that obligation on the next sweep.
    def due(cursor) do
      now = DateTime.utc_now()

      Repo.without_query_telemetry(fn ->
        Attempt
        |> Ash.Query.filter(
          state == :active and (deadline <= ^now or (warning == :pending and warning_at <= ^now))
        )
        |> after_cursor(cursor)
        |> Ash.Query.sort([:warning_at, :id])
        |> Ash.Query.select([:id, :warning_at, :deadline])
        |> Ash.Query.limit(16)
        |> Ash.read(authorize?: false)
      end)
    end

    defp after_cursor(query, nil), do: query

    defp after_cursor(query, {time, id}),
      do: Ash.Query.filter(query, warning_at > ^time or (warning_at == ^time and id > ^id))

    def expire(id) do
      transaction(fn ->
        with {:ok, %Attempt{} = row} <- Ash.get(Attempt, id, lock: :for_update, authorize?: false),
             false <- DateTime.before?(DateTime.utc_now(), row.deadline),
             :ok <- settle(row) do
          :expired
        else
          _ -> @denied
        end
      end)
    end

    defp settle(%{state: :expired}), do: :ok

    defp settle(row) do
      with {:ok, _} <- Ash.update(row, %{}, action: :expire, authorize?: false), do: :ok
    end

    defp start_locked(
           credentials,
           %{purchase_id: purchase, author_id: author, locale: locale, binding: binding} = request
         ) do
      with {:ok, right} <- Entitlements.locked_attempt_source(purchase),
           {:ok, %{binding: ^binding}} <- Publications.eligible_version(author, locale),
           :ok <- authorize(credentials, right.recipient_id),
           {:ok, history} <- Temperament.latest_paid_assessment_delivery(right.recipient_id),
           now = DateTime.utc_now(),
           true <- eligible?(history, now) do
        admit(right, request, now)
      else
        _ -> @denied
      end
    end

    defp credentials?(%{session_id: id, token: token})
         when is_binary(token) and byte_size(token) <= 8192, do: uuid?(id)

    defp credentials?(_), do: false

    defp bounded?(credentials, %{
           id: candidate,
           digest: digest,
           version: version,
           reviews: reviews
         })
         when is_binary(digest) and
                byte_size(digest) == 64 and
                is_integer(version) and version > 0 and is_map(reviews) and map_size(reviews) == 5 do
      credentials?(credentials) and uuid?(candidate) and
        Enum.all?(~w(methodology content editorial en af), &uuid?(reviews[&1]))
    end

    defp bounded?(_, _), do: false

    defp current(id, operation) do
      if uuid?(id) and valid_access?(operation),
        do: transaction(fn -> current_locked(id, operation) end),
        else: @denied
    end

    defp valid_access?(:post), do: true
    defp valid_access?({_, credentials}), do: credentials?(credentials)

    defp current_locked(id, operation) do
      with {:ok, %Attempt{} = original} <- Ash.get(Attempt, id, authorize?: false),
           {:ok, %{id: credit, recipient_id: recipient}} <-
             Entitlements.locked_attempt_source(original.purchase_id),
           true <- credit == original.right_id and recipient == original.recipient_id,
           {:ok, binding} <- Publications.pinned(original),
           :ok <- access(operation, recipient),
           {:ok, %Attempt{} = row} <-
             Ash.get(Attempt, id, lock: :for_update, authorize?: false),
           {:ok, history} <- Temperament.latest_paid_assessment_delivery(recipient),
           now = DateTime.utc_now(),
           true <- eligible?(history, now) do
        perform(operation, row, binding, now)
      else
        _ -> @denied
      end
    end

    defp access(:post, id) do
      with {:ok, :allowed} <- Identity.locked_fixture_recipient(id),
           :allowed <- SyntheticSuppression.attempt_status_locked(id),
           do: :ok
    end

    defp access({_, credentials}, id), do: authorize(credentials, id)

    defp perform({:status, _}, row, binding, now) do
      if row.state == :active and not DateTime.before?(now, row.deadline) do
        with {:ok, expired} <- Ash.update(row, %{}, action: :expire, authorize?: false),
             do: view(expired, binding)
      else
        view(row, binding)
      end
    end

    defp perform(operation, row, _, now) do
      cond do
        not open?(row, now) ->
          @denied

        DateTime.before?(now, row.warning_at) ->
          @denied

        operation == :post and row.warning == :pending ->
          with {:ok, _} <-
                 Ash.update(row, %{warning: :posted}, action: :resolve_warning, authorize?: false),
               do: :posted

        operation == :post and row.warning == :posted ->
          :posted

        row.warning == :posted ->
          %{locale: row.locale, deadline: row.deadline}

        true ->
          @denied
      end
    end

    defp view(row, binding),
      do:
        Map.put(Map.take(row, [:id, :state, :started_at, :deadline, :locale]), :binding, binding)

    defp uuid?(id), do: is_binary(id) and byte_size(id) == 36 and Ecto.UUID.cast(id) == {:ok, id}
    def open?(row, now), do: row.state == :active and DateTime.before?(now, row.deadline)
    def eligible?(:none, _), do: true
    def eligible?(%{anniversary: date}, now), do: DateTime.compare(now, date) != :lt

    defp authorize(credentials, id) do
      with {:ok, %{account_id: ^id}} <- Identity.authorize_canonical_session(credentials),
           :allowed <- SyntheticSuppression.attempt_status_locked(id),
           {:ok, %{account_id: ^id}} <- Identity.authorize_canonical_session(credentials) do
        :ok
      else
        _ -> @denied
      end
    end

    defp transaction(fun) do
      case Repo.without_query_telemetry(fn -> Ash.transact(Attempt, fun) end) do
        {:ok, status} when status in [:posted, :expired] -> {:ok, status}
        {:ok, %{} = result} -> {:ok, result}
        _ -> @denied
      end
    end

    defp admit(right, request, now) do
      attrs =
        Map.take(request, [:purchase_id, :author_id, :operation_id, :locale])
        |> Map.merge(%{
          recipient_id: right.recipient_id,
          right_id: right.id,
          candidate_id: request.binding.id
        })

      query = Ash.Query.filter(Attempt, recipient_id == ^right.recipient_id)

      with {:ok, previous} <-
             Ash.read_one(Ash.Query.filter(query, operation_id == ^request.operation_id),
               authorize?: false
             ),
           {:ok, row} <- save(previous, query, attrs, now) do
        view(row, request.binding)
      else
        _ -> @denied
      end
    end

    defp save(nil, query, attrs, now) do
      with {:ok, active} <-
             Ash.read_one(Ash.Query.filter(query, state == :active), authorize?: false),
           :ok <- vacant(active, now) do
        times = %{
          started_at: now,
          deadline: DateTime.add(now, 720, :hour),
          warning_at: DateTime.add(now, 672, :hour)
        }

        Ash.create(Attempt, Map.merge(attrs, times), action: :start, authorize?: false)
      end
    end

    defp save(row, _, attrs, now) do
      if open?(row, now) and Map.take(row, Map.keys(attrs)) == attrs,
        do: {:ok, row},
        else: @denied
    end

    defp vacant(nil, _), do: :ok

    defp vacant(row, now) do
      with false <- DateTime.before?(now, row.deadline),
           do: settle(row)
    end
  end
end
