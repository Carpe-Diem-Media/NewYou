defmodule NewYou.Proof.Well641ProfileChoiceRestart do
  @moduledoc false
  alias NewYou.{Repo, Temperament, Identity}
  alias NewYou.Temperament.{ProfileSelection, ProfileChoiceBinding, CurrentProfileSelection}
  alias Ecto.Adapters.SQL.Sandbox
  require Ash.Query

  @denied {:error, :profile_unavailable}
  @checkpoint [:new_you, :temperament, :profile_choice, :checkpoint]

  def input(data) when is_binary(data) and byte_size(data) <= 16_384 do
    with {:ok,
          %{
            "purchase" => purchase,
            "delivery" => delivery,
            "input" => input,
            "cut" => cut,
            "selected" => selected,
            "credentials" => auth,
            "fixture_key" => encoded
          } = value} <- Jason.decode(data),
         true <- map_size(value) == 7 and cut in ["before", "after", "recover", "retry", "denied"],
         true <- Enum.all?([purchase, delivery], &uuid?/1),
         true <- valid_selected?(cut, selected),
         {:ok, credentials} <- decode_credentials(auth),
         {:ok, request} <- decode_request(input),
         {:ok, key} <- Base.decode64(encoded),
         true <- byte_size(key) == 32 do
      {:ok,
       %{
         purchase: purchase,
         delivery: delivery,
         input: request,
         cut: cut,
         selected: selected,
         credentials: credentials,
         key: key
       }}
    else
      _ -> @denied
    end
  end

  def input(_), do: @denied

  defp decode_credentials(%{"session_id" => id, "token" => token} = auth)
       when map_size(auth) == 2 and is_binary(token) and byte_size(token) in 1..4096 do
    if uuid?(id), do: {:ok, %{session_id: id, token: token}}, else: @denied
  end

  defp decode_credentials(_), do: @denied

  defp decode_request(%{"incumbent_ref" => id, "operation_id" => op, "choice" => kind} = request)
       when map_size(request) == 3 and kind in ["digital", "keep"] do
    if selection_id?(id) and uuid?(op),
      do: {:ok, %{incumbent_ref: id, operation_id: op, choice: decode_kind(kind)}},
      else: @denied
  end

  defp decode_request(_), do: @denied
  defp decode_kind("digital"), do: :digital
  defp decode_kind("keep"), do: :keep
  defp valid_selected?(cut, nil) when cut in ["before", "after", "recover"], do: true
  defp valid_selected?(cut, selected) when cut in ["retry", "denied"], do: selection_id?(selected)
  defp valid_selected?(_, _), do: false

  defp selection_id?(value),
    do: is_integer(value) and value > 0 and value <= 9_223_372_036_854_775_807

  defp uuid?(value),
    do: is_binary(value) and byte_size(value) == 36 and Ecto.UUID.cast(value) == {:ok, value}

  def execute(request) do
    :ok = Sandbox.checkout(Repo, sandbox: false)

    try do
      Application.put_env(:new_you, :identity_token_signing_secret, request.key)
      IO.puts("P815_STARTED")
      IO.puts("P815_OPERATION")
      execute_cut(request)
    after
      Sandbox.checkin(Repo)
    end
  end

  defp execute_cut(%{cut: "before"} = request) do
    {:ok, %{account_id: recipient}} = Identity.authorize_canonical_session(request.credentials)
    owner = self()
    id = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach(
        id,
        @checkpoint,
        fn _, _, %{stage: :before_current_recheck}, _ ->
          if self() == owner do
            true = Repo.in_transaction?()
            assert_exact_choice(request, recipient)

            @denied =
              Temperament.profile_choice(request.credentials, request.purchase, request.delivery)

            interrupt()
          end
        end,
        nil
      )

    try do
      confirm(request)
      raise "missing precommit cut"
    after
      :telemetry.detach(id)
    end
  end

  defp execute_cut(%{cut: "after"} = request) do
    result = confirm(request)
    {:ok, %{account_id: recipient}} = Identity.authorize_canonical_session(request.credentials)
    true = assert_exact_choice(request, recipient) == result.selection_ref
    interrupt()
  end

  defp execute_cut(%{cut: cut} = request) when cut in ["recover", "retry"] do
    result = confirm(request)
    true = cut == "recover" or result.selection_ref == request.selected

    {:ok, ^result} =
      Temperament.profile_choice(request.credentials, request.purchase, request.delivery)

    {:ok, %{account_id: recipient}} = Identity.authorize_canonical_session(request.credentials)
    true = assert_exact_choice(request, recipient) == result.selection_ref
    IO.puts("S1_COMPLETED")
  end

  defp execute_cut(%{cut: "denied"} = request) do
    @denied =
      Temperament.confirm_profile_choice(
        request.credentials,
        request.purchase,
        request.delivery,
        request.input
      )

    @denied = Temperament.profile_choice(request.credentials, request.purchase, request.delivery)
    IO.puts("S1_COMPLETED")
  end

  defp confirm(request) do
    {:ok, %{selection_ref: id} = result} =
      Temperament.confirm_profile_choice(
        request.credentials,
        request.purchase,
        request.delivery,
        request.input
      )

    true = selection_id?(id)
    result
  end

  defp assert_exact_choice(request, recipient) do
    %{operation_id: op, incumbent_ref: incumbent, choice: kind} = request.input
    delivery = request.delivery

    %ProfileSelection{id: id, choice_kind: ^kind} =
      ProfileSelection
      |> Ash.Query.filter(recipient_id == ^recipient and operation_id == ^op)
      |> Ash.read_one!(authorize?: false)

    %CurrentProfileSelection{selection_id: ^id} =
      Ash.get!(CurrentProfileSelection, recipient, authorize?: false)

    %ProfileChoiceBinding{recipient_id: ^recipient, incumbent_id: ^incumbent, offer_id: ^delivery} =
      Ash.get!(ProfileChoiceBinding, id, authorize?: false)

    id
  end

  defp interrupt do
    IO.puts("P815_CHECKPOINT")
    IO.puts("P815_INTERRUPT_READY")
    Process.sleep(:infinity)
  end
end

:test = Mix.env()

try do
  {:ok, request} = NewYou.Proof.Well641ProfileChoiceRestart.input(IO.gets(""))
  NewYou.Proof.Well641ProfileChoiceRestart.execute(request)
rescue
  _ ->
    IO.puts("WELL641_PHYSICAL_FAILED")
    System.halt(1)
catch
  _, _ ->
    IO.puts("WELL641_PHYSICAL_FAILED")
    System.halt(1)
end
