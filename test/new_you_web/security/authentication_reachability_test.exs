defmodule NewYouWeb.Security.AuthenticationReachabilityTest do
  use ExUnit.Case, async: true

  test "the framework strategy remains password-only with no generated sign-in or OAuth routes" do
    resources =
      :new_you
      |> Ash.Info.domains()
      |> Enum.flat_map(&Ash.Domain.Info.resources/1)
      |> Enum.filter(&(AshAuthentication in Ash.Resource.Info.extensions(&1)))

    assert resources == [NewYou.Identity.Account]

    assert [%AshAuthentication.Strategy.Password{} = password] =
             AshAuthentication.Info.authentication_strategies(NewYou.Identity.Account)

    refute password.sign_in_enabled?
    refute password.registration_enabled?
    refute password.sign_in_tokens_enabled?
    assert password.resettable == nil
    assert AshAuthentication.Info.authentication_add_ons(NewYou.Identity.Account) == []

    assert Enum.sort(
             Enum.map(Ash.Resource.Info.actions(NewYou.Identity.Account), &{&1.type, &1.name})
           ) ==
             [
               {:action, :authenticate_magic_link},
               {:action, :confirm_email},
               {:action, :reset_password},
               {:create, :register},
               {:read, :get_by_subject},
               {:read, :read},
               {:update, :advance_reconciliation_version},
               {:update, :apply_primary_email_change},
               {:update, :cancel_primary_email_change},
               {:update, :confirm_primary_email_change},
               {:update, :delay_primary_email_change},
               {:update, :expire_primary_email_change},
               {:update, :hold_for_recovery},
               {:update, :hold_primary_email_change},
               {:update, :invalidate_grant_assurance},
               {:update, :issue_primary_email_change_confirmation},
               {:update, :mark_email_verified},
               {:update, :place_security_hold},
               {:update, :reauthenticate_primary_email_change},
               {:update, :record_security_hold_attempt},
               {:update, :refresh_primary_email_change_assurance},
               {:update, :reject_primary_email_change},
               {:update, :release_security_hold},
               {:update, :replace_password},
               {:update, :request_primary_email_change},
               {:update, :retire_reconciled_identity},
               {:update, :review_primary_email_change},
               {:update, :review_security_hold},
               {:update, :set_preferred_language},
               {:update, :supersede_primary_email_change},
               {:update, :update_privileged_mfa}
             ]

    for action <- [
          :advance_reconciliation_version,
          :retire_reconciled_identity,
          :reset_password,
          :replace_password,
          :hold_for_recovery,
          :request_primary_email_change,
          :reauthenticate_primary_email_change,
          :refresh_primary_email_change_assurance,
          :issue_primary_email_change_confirmation,
          :confirm_primary_email_change,
          :delay_primary_email_change,
          :review_primary_email_change,
          :apply_primary_email_change,
          :cancel_primary_email_change,
          :expire_primary_email_change,
          :reject_primary_email_change,
          :hold_primary_email_change,
          :supersede_primary_email_change
        ] do
      refute Ash.Resource.Info.action(NewYou.Identity.Account, action).public?
    end

    assert AshAuthentication.Strategy.routes(password) == []
  end

  test "SQL resources have no context-tenant prefix path" do
    for domain <- Ash.Info.domains(:new_you),
        resource <- Ash.Domain.Info.resources(domain),
        Ash.Resource.Info.data_layer(resource) == AshPostgres.DataLayer do
      assert Ash.Resource.Info.multitenancy_strategy(resource) == nil
      assert AshPostgres.DataLayer.Info.repo(resource, :read) == NewYou.Repo
    end
  end

  test "browser pipeline has no authenticated-session loader" do
    plugs = NewYouWeb.Router.__info__(:functions)
    assert {:browser, 2} in plugs

    conn =
      Plug.Test.conn(:get, "/")
      |> Plug.Test.init_test_session(%{})
      |> NewYouWeb.Router.call(NewYouWeb.Router.init([]))

    refute Map.has_key?(conn.assigns, :current_user)
    refute Map.has_key?(conn.assigns, :current_account)
  end

  test "router exposes only the reviewed public, registration and explicit proof endpoints" do
    routes =
      NewYouWeb.Router.__routes__()
      |> Enum.map(&{&1.verb, &1.path, &1.plug, &1.plug_opts})
      |> Enum.sort()

    assert routes ==
             Enum.sort([
               {:get, "/en", NewYouWeb.PublicHomeController, :show},
               {:get, "/af", NewYouWeb.PublicHomeController, :show},
               {:post, "/language", NewYouWeb.PublicHomeController, :language},
               {:get, "/", NewYouWeb.RegistrationController, :new},
               {:get, "/dev/frames", Phoenix.LiveView.Plug, :frames},
               {:get, "/dev/frames/preview", Phoenix.LiveView.Plug, :frame_preview},
               {:get, "/operations/pricing", Phoenix.LiveView.Plug, :index},
               {:get, "/operations/methodology/:locale", NewYouWeb.MethodologyController, :index},
               {:post, "/operations/methodology/:locale", NewYouWeb.MethodologyController,
                :submit},
               {:get, "/checkout/:locale", NewYouWeb.CheckoutController, :offers},
               {:post, "/checkout/:locale/review", NewYouWeb.CheckoutController, :review},
               {:post, "/checkout/:locale/accept", NewYouWeb.CheckoutController, :accept},
               {:post, "/checkout/:locale/status/:id/handoff", NewYouWeb.CheckoutController,
                :handoff},
               {:get, "/checkout/:locale/status/:id", NewYouWeb.CheckoutStatusController, :show},
               {:get, "/health-fixture/:locale", NewYouWeb.HealthFixtureController, :show},
               {:post, "/health-fixture/:locale", NewYouWeb.HealthFixtureController, :submit},
               {:get, "/temperament/:locale", NewYouWeb.DeclaredProfileController, :show},
               {:get, "/temperament/:locale/pause", NewYouWeb.DeclaredProfileController, :pause},
               {:post, "/temperament/:locale", NewYouWeb.DeclaredProfileController, :submit},
               {:post, "/temperament/:locale/continue", NewYouWeb.DeclaredProfileController,
                :submit},
               {:get, "/dev/learn", Phoenix.LiveView.Plug, :home},
               {:get, "/dev/learn/studio", Phoenix.LiveView.Plug, :studio},
               {:get, "/dev/dashboard", Phoenix.LiveView.Plug, :index},
               {:get, "/dev/operations", Phoenix.LiveView.Plug, :centre},
               {:get, "/dev/operations/participants", Phoenix.LiveView.Plug, :participants},
               {:get, "/dev/operations/health", Phoenix.LiveView.Plug, :health},
               {:get, "/dev/operations/food", Phoenix.LiveView.Plug, :food},
               {:get, "/dev/operations/recipes", Phoenix.LiveView.Plug, :recipes},
               {:get, "/dev/operations/nutrition", Phoenix.LiveView.Plug, :nutrition},
               {:get, "/dev/operations/plans", Phoenix.LiveView.Plug, :plans},
               {:get, "/dev/operations/safety", Phoenix.LiveView.Plug, :safety},
               {:get, "/dev/operations/care", Phoenix.LiveView.Plug, :care},
               {:get, "/dev/participant", Phoenix.LiveView.Plug, :today},
               {:get, "/dev/participant/week", Phoenix.LiveView.Plug, :week},
               {:get, "/dev/participant/track", Phoenix.LiveView.Plug, :track},
               {:get, "/dev/participant/progress", Phoenix.LiveView.Plug, :progress},
               {:get, "/dev/participant/health", Phoenix.LiveView.Plug, :health},
               {:get, "/dev/participant/care", Phoenix.LiveView.Plug, :care},
               {:get, "/dev/design-system", Phoenix.LiveView.Plug, :index},
               {:get, "/dev/design-system/preview", Phoenix.LiveView.Plug, :preview},
               {:get, "/register", NewYouWeb.RegistrationController, :new},
               {:post, "/register", NewYouWeb.RegistrationController, :create},
               {:post, "/verification/resend", NewYouWeb.RegistrationController, :resend},
               {:get, "/verification/confirm", NewYouWeb.EmailVerificationController, :show},
               {:post, "/verification/confirm", NewYouWeb.EmailVerificationController, :confirm},
               {:get, "/recovery", NewYouWeb.RecoveryController, :new},
               {:get, "/recovery/confirm", NewYouWeb.RecoveryController, :show},
               {:post, "/recovery", NewYouWeb.RecoveryController, :request},
               {:post, "/recovery/confirm", NewYouWeb.RecoveryController, :confirm},
               {:post, "/recovery/complete", NewYouWeb.RecoveryController, :complete},
               {:post, "/recovery/cancel", NewYouWeb.RecoveryController, :cancel},
               {:get, "/password/reset", NewYouWeb.PasswordResetController, :new},
               {:post, "/password/reset", NewYouWeb.PasswordResetController, :request},
               {:get, "/password/reset/confirm", NewYouWeb.PasswordResetController, :show},
               {:post, "/password/reset/confirm", NewYouWeb.PasswordResetController, :confirm},
               {:get, "/primary-email-change/confirm", NewYouWeb.PrimaryEmailChangeController,
                :show},
               {:post, "/primary-email-change/confirm", NewYouWeb.PrimaryEmailChangeController,
                :confirm},
               {:get, "/login/magic", NewYouWeb.MagicLoginController, :new},
               {:post, "/login/magic", NewYouWeb.MagicLoginController, :request},
               {:get, "/login/magic/confirm", NewYouWeb.MagicLoginController, :show},
               {:post, "/login/magic/confirm", NewYouWeb.MagicLoginController, :confirm},
               {:get, "/legal/terms", NewYouWeb.RegistrationController, :terms},
               {:get, "/legal/privacy", NewYouWeb.RegistrationController, :privacy}
             ])
  end
end
