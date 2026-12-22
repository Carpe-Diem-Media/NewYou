if System.get_env("NEWYOU_DISPOSABLE_TEST_ID") do
  defmodule FP005Lab.ProgressReferralTest do
    use ExUnit.Case, async: false

    alias Ecto.Adapters.SQL.Sandbox
    alias FP005Lab.Library
    alias NewYou.{FP004Lab, Repo}
    alias NewYou.FP004Lab.{Fixture, ProgressReferral}

    defmodule Migration do
      use Ecto.Migration

      def change do
        System.fetch_env!("NEWYOU_DISPOSABLE_TEST_ID")

        create table(:fp005_lab_progress_intents, primary_key: false) do
          add :health_receipt, references(:fp004_lab_events, type: :uuid), primary_key: true
          add :intent, :binary, null: false
        end
      end
    end

    setup_all do
      :ok = Fixture.migrate()
      Sandbox.mode(Repo, :auto)

      try do
        result = Ecto.Migrator.up(Repo, 20_261_222_000_479, Migration, log: false)
        true = result in [:ok, :already_up]
        :ok
      after
        Sandbox.mode(Repo, :manual)
      end
    end

    setup do
      :ok = Sandbox.checkout(Repo)
      Fixture.subject()
    end

    test "lost progress acknowledgement reconciles to one persisted Health observation", c do
      delivery = %{
        subject: c.subject,
        right: c.credentials.right,
        plan: "synthetic-plan",
        pin: %{shared: "s", en: "e", af: "a"},
        result: [:fictional_slot]
      }

      authority = %{right: c.credentials.right, access: true, purpose: true}
      entry = %{id: "daily", period: :daily, value: "helpful", health_fact: "synthetic-a"}
      owner = &ProgressReferral.accept(&1, c.credentials, c.input.effective_at)
      {:ok, original} = Library.new(delivery)

      # The Health write succeeded but the progress process did not retain its
      # returned state. Retrying the original command must not create another.
      assert {:ok, _lost} = Library.record(original, c.subject, authority, entry, owner)

      for changed <- [%{entry | value: "other"}, %{entry | period: :weekly}] do
        assert {:error, :conflict} =
                 Library.record(original, c.subject, authority, changed, owner)
      end

      assert {:ok, state} = Library.record(original, c.subject, authority, entry, owner)
      assert {:ok, ^state} = Library.record(state, c.subject, authority, entry, owner)

      assert {:ok, [event]} = FP004Lab.history(c.subject, c.credentials)
      assert event.value == "synthetic-a"
      expected = %{id: "daily", period: :daily, value: "helpful", health_receipt: event.id}
      assert state.entries == %{"daily" => expected}
      assert {:ok, [^expected]} = Library.progress(state, c.subject, authority)

      # Editing the Health portion is a different intent; the existing owner
      # refuses to reinterpret the accepted operation as an edited observation.
      edited = %{entry | health_fact: "synthetic-b"}

      assert {:error, :referral_failed} =
               Library.record(state, c.subject, authority, edited, owner)

      assert {:ok, [^event]} = FP004Lab.history(c.subject, c.credentials)
    end
  end
end
