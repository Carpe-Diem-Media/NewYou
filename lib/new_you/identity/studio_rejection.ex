defmodule NewYou.Identity.StudioRejection do
  @moduledoc "Identity’s source confirmation when Audit cannot retain an E1 rejection."
  use Ash.Resource,
    otp_app: :new_you,
    domain: NewYou.Identity,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "identity_studio_rejections"
    repo NewYou.Repo
  end

  actions do
    read :read do
      primary? true
      public? false
    end

    if Mix.env() == :test do
      create :confirm do
        public? false
        accept [:attempt_id]
      end
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    attribute :attempt_id, :uuid, primary_key?: true, allow_nil?: false
    create_timestamp :rejected_at
  end

  if Mix.env() == :test do
    @doc false
    def confirm(attempt) do
      Ash.create(__MODULE__, %{attempt_id: attempt}, action: :confirm, authorize?: false)
    end

    @doc false
    def confirmed?(attempt) do
      match?({:ok, %__MODULE__{}}, Ash.get(__MODULE__, attempt, authorize?: false))
    end
  end
end
