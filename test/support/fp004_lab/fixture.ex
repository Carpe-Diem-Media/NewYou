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
      result = Ecto.Migrator.up(Repo, 20_261_212_000_001, FP004Lab.Migration, log: false)
      true = result in [:ok, :already_up]
      :ok
    after
      Sandbox.mode(Repo, :manual)
    end
  end

  # Never let a failed negative assertion print a newly minted capability.
  def generation_status({:ok, _capability}), do: :issued
  def generation_status({:error, reason}), do: {:error, reason}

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
