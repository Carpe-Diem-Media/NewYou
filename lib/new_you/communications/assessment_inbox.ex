if Mix.env() == :test do
  defmodule NewYou.Communications.AssessmentInbox do
    @moduledoc false
    alias NewYou.Communications.AssessmentReminder
    alias NewYou.Temperament.Attempts
    @denied {:error, :unavailable}

    def execute(id) do
      transact(fn ->
        case Attempts.warning_source_locked(id, :post) do
          {:ok, _} -> resolve(id, :posted)
          {:error, :obsolete} -> resolve(id, :suppressed)
          _ -> @denied
        end
      end)
    end

    def read(credentials, id) do
      transact(fn ->
        with {:ok, source} <- Attempts.warning_source_locked(id, {:inbox, credentials}),
             {:ok, %{outcome: :posted}} <- receipt(id) do
          NewYou.Content.AssessmentWarning.render(source.locale, source.deadline)
        else
          _ -> @denied
        end
      end)
    end

    @doc false
    def execute_external(evidence) do
      transact(fn ->
        with {:ok, %{id: id} = source} <- Attempts.external_warning_post_locked(evidence),
             :posted <- resolve(id, :posted),
             {:ok, ^source} <- Attempts.external_warning_post_locked(evidence) do
          :posted
        else
          _ -> @denied
        end
      end)
    end

    @doc false
    def read_external(credentials, id) do
      # A nested posting result is only a technical acknowledgement until its
      # enclosing transaction commits. Never render an uncommitted receipt.
      if Ash.DataLayer.in_transaction?(AssessmentReminder) do
        @denied
      else
        transact(fn -> read_external_locked(credentials, id) end)
      end
    end

    defp read_external_locked(credentials, id) do
      with {:ok, source} <- Attempts.external_warning_read_locked(credentials, id),
           {:ok, %{outcome: :posted}} <- receipt(id),
           {:ok, ^source} <- Attempts.external_warning_read_locked(credentials, id) do
        NewYou.Content.AssessmentWarning.render(source.locale, source.deadline)
      else
        _ -> @denied
      end
    end

    # Purchase and publication locks serialize resolution. The receipt is
    # the inbox item itself, so a lost reply never requires another send.
    defp resolve(id, outcome) do
      case receipt(id) do
        {:ok, nil} ->
          with {:ok, _} <-
                 Ash.create(AssessmentReminder, %{attempt_id: id, outcome: outcome},
                   action: :resolve,
                   authorize?: false
                 ),
               do: outcome

        {:ok, %{outcome: ^outcome}} ->
          outcome

        _ ->
          @denied
      end
    end

    defp receipt(id), do: Ash.get(AssessmentReminder, id, authorize?: false, error?: false)

    defp transact(fun) do
      case NewYou.Repo.without_query_telemetry(fn -> Ash.transact(AssessmentReminder, fun) end) do
        {:ok, :posted} -> {:ok, :posted}
        {:ok, %{} = message} -> {:ok, message}
        _ -> @denied
      end
    end
  end
end
