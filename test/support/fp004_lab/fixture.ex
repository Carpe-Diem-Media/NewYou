defmodule NewYou.FP004Lab.Fixture do
  @moduledoc false
  alias Ecto.Adapters.SQL.Sandbox
  alias NewYou.{FP004Lab, Repo}

  # The wrapper checks the server marker and restricted role before app startup.
  # Migrator needs two independent connections. All lab suites run synchronously.
  def migrate do
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
    Sandbox.mode(Repo, :auto)

    try do
      result = Ecto.Migrator.up(Repo, 20_261_218_000_001, FP004Lab.Migration, log: false)
      true = result in [:ok, :already_up]

      # Old resolution rows have no origin receipt and are kept as history;
      # never infer a new receipt from an old outcome.
      result =
        Ecto.Migrator.up(Repo, 20_261_222_000_399, FP004Lab.ObservationReceiptMigration,
          log: false
        )

      true = result in [:ok, :already_up]
      :ok
    after
      Sandbox.mode(Repo, :manual)
    end
  end

  # Never let a failed negative assertion print a newly minted capability.
  def generation_status({:ok, _capability}), do: :issued

  def generation_status({:error, reason}) when reason in [:denied, :unavailable],
    do: {:error, reason}

  def generation_status(_), do: :unexpected

  # Assertions only see a status or count, even when a denial unexpectedly succeeds.
  def issued!({:ok, token}) when is_binary(token) and byte_size(token) == 43, do: token
  def issued!(_), do: ExUnit.Assertions.flunk("expected an issued export capability")

  def release_status({:ok, rows}) when is_list(rows), do: {:ok, length(rows)}

  def release_status({:error, reason}) when reason in [:denied, :unavailable],
    do: {:error, reason}

  def release_status(_), do: :unexpected

  def assert_projection!(result, events) do
    fields = [
      :id,
      :kind,
      :value,
      :parent_id,
      :effective_at,
      :version,
      :operation_at,
      :recorded_at
    ]

    expected = Enum.map(events, &Map.take(&1, fields))

    unless result === {:ok, expected}, do: ExUnit.Assertions.flunk("unexpected export projection")
  end

  def subject do
    id = Ecto.UUID.generate()
    session = Ecto.UUID.generate()
    right = Ecto.UUID.generate()
    purpose = Ecto.UUID.generate()
    owner = Ecto.UUID.generate()
    :ok = FP004Lab.register(id, session, right, purpose, owner)
    :ok = FP004Lab.review(id, owner)

    %{
      subject: id,
      owner: owner,
      credentials: %{session: session, right: right, purpose: purpose},
      input: %{
        operation_id: Ecto.UUID.generate(),
        kind: :observation,
        effective_at: ~U[2026-01-01 00:00:00Z],
        value: "synthetic-a"
      }
    }
  end
end
