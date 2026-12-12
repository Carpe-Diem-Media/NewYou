defmodule NewYou.FP004Lab.Restart do
  @moduledoc false
  def check do
    # Only a private pipe carries the two disposable fixture identities.
    System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")
    alias NewYou.FP004Lab
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(NewYou.Repo, sandbox: false)

    %{
      "live" => live,
      "suppressed" => suppressed,
      "stale" => stale,
      "id" => id,
      "second" => second
    } = IO.gets("") |> Jason.decode!()

    operation = fn row ->
      %{"session" => session, "right" => right, "purpose" => purpose} = row["credentials"]
      {:ok, time, 0} = DateTime.from_iso8601(row["input"]["effective_at"])
      credentials = %{session: session, right: right, purpose: purpose}

      input = %{
        operation_id: row["input"]["operation_id"],
        effective_at: time,
        kind: :observation,
        value: row["input"]["value"]
      }

      {FP004Lab.history(row["subject"], credentials),
       FP004Lab.write(row["subject"], credentials, input)}
    end

    {{:ok, [%{id: ^id, value: "synthetic-a"}, %{id: ^second, value: "synthetic-b"}]},
     {:ok, %{id: ^id}}} = operation.(live)

    {{:error, :denied}, {:error, :denied}} = operation.(stale)
    {{:error, :denied}, {:error, :denied}} = operation.(suppressed)
    IO.puts("FP004_RESTART_OK")
  end
end
