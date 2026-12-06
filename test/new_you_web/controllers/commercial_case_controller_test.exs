defmodule NewYouWeb.CommercialCaseControllerTest do
  use ExUnit.Case, async: false

  import NewYou.Commerce.OfferFixtures, only: [publish!: 2]
  import Phoenix.ConnTest
  import Plug.Conn

  alias NewYou.{Identity, Privacy}
  alias NewYou.Commerce.{FixtureCommercialDecision, FixtureRefund, PaidFixtureBundle}
  alias NewYou.Identity.CommercialGrantFixture, as: Grants
  alias NewYou.Proof.{P805, P813HoldFixture, PrivilegedAccessSeam}

  require Ash.Query

  @endpoint NewYouWeb.Endpoint
  @path "/dev/operator/commercial-case"

  setup do
    previous = Application.fetch_env(:new_you, :fp001_development_entry)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:new_you, :fp001_development_entry, value)
        :error -> Application.delete_env(:new_you, :fp001_development_entry)
      end
    end)
  end

  for {component, sibling, amount, sibling_amount} <- [
        {:plan, :assessment, "ZAR 349.00", "ZAR 200.00"},
        {:assessment, :plan, "ZAR 200.00", "ZAR 349.00"}
      ] do
    test "Finance corrects the #{component} through the browser while Support stays read-only" do
      component = unquote(component)
      sibling = unquote(sibling)

      P813HoldFixture.with_fixture(fn fixture ->
        Application.put_env(:new_you, :fp001_development_entry, true)

        PaidFixtureBundle.with_paid_bundle(fn paid ->
          case_id = paid.accepted.purchase_id
          payer = paid.payer.account_id

          publish!(:bundle, %{
            amount_minor: 56_900,
            plan_list_minor: 40_900,
            assessment_list_minor: 25_900
          })

          issuer = P813HoldFixture.factor_member()
          support = P813HoldFixture.factor_member()

          finance =
            Grants.approve(
              case_id,
              payer,
              issuer,
              fixture.approver,
              :approve_finance_commercial_grant
            )

          readers =
            Grants.approve(
              case_id,
              payer,
              issuer,
              fixture.approver,
              :approve_support_commercial_grant
            )

          Grants.step_up!(issuer)
          maker = fixture.actor
          checker = fixture.reviewer

          grant = fn subject, scope ->
            approval = if scope == :support_commercial_read, do: readers, else: finance
            Grants.issue!(issuer, approval, subject, scope).id
          end

          g = %{
            inspect: grant.(maker, :finance_inspect),
            propose: grant.(maker, :finance_correct_propose),
            self_approve: grant.(maker, :finance_correct_approve),
            apply: grant.(maker, :finance_correct_apply),
            reconcile: grant.(maker, :finance_reconcile),
            close: grant.(maker, :finance_close),
            check_inspect: grant.(checker, :finance_inspect),
            check: grant.(checker, :finance_correct_approve),
            support: grant.(support, :support_commercial_read)
          }

          assert :ok = Privacy.allow_fixture_commercial_case(payer, case_id)

          secrets =
            [maker.password, payer, paid.recipient.account_id, paid.payment.id] ++ Map.values(g)

          # Finance opens the case and sees the accepted allocation, not the repriced catalogue.
          page = open(maker, "finance", case_id, g.inspect, 0)
          body = html_response(page, 200)
          assert get_resp_header(page, "cache-control") == ["no-store"]
          assert get_resp_header(page, "referrer-policy") == ["no-referrer"]
          assert body =~ "Finance view"
          assert body =~ "ZAR 349.00"
          assert body =~ "ZAR 200.00"
          assert body =~ "ZAR 549.00"
          refute body =~ "409.00"
          refute body =~ "259.00"
          assert body =~ "No correction has been proposed."
          assert status_of(body, "case-correction-status") == "No correction"
          refute_secrets(body, secrets)
          maker_state = state(body)

          # Support sees statuses only. Its sealed state carries no decision or
          # allocation, so the page refuses mutations before any owner call.
          handler = observe_queries()

          {support_page, log} =
            ExUnit.CaptureLog.with_log(fn -> open(support, "support", case_id, g.support, 30) end)

          support_body = html_response(support_page, 200)
          assert support_body =~ "Support view"

          for hidden <- [
                "Accepted allocation",
                "ZAR",
                "Latest correction decision",
                "case-propose"
              ] do
            refute support_body =~ hidden
          end

          refute_secrets(support_body, secrets)
          support_state = state(support_body)

          for grant_id <- [g.support, g.propose] do
            refused =
              submit(support, %{
                "intent" => "propose",
                "state" => support_state,
                "grant_id" => grant_id,
                "component" => "#{component}"
              })

            assert html_response(refused, 409) =~ "Action not completed."
            assert html_response(refused, 409) =~ "Support view"
            assert get_resp_header(refused, "cache-control") == ["no-store"]
            assert get_resp_header(refused, "referrer-policy") == ["no-referrer"]
          end

          :telemetry.detach(handler)
          refute_received {:payload_query, _}
          refute_secrets(log, secrets)
          assert [] == decisions(case_id)

          # Another session cannot use Finance state, and forged state is rejected.
          assert html_response(
                   submit(support, %{"intent" => "refresh", "state" => maker_state}),
                   403
                 ) =~ "Case unavailable."

          assert submit(maker, %{"intent" => "refresh", "state" => maker_state <> "x"}).status ==
                   403

          # The same actor's other stepped-up Session cannot reuse this Session's state.
          {:ok, other} =
            Identity.authenticate_password(P805.account!(maker.id).email, maker.password)

          other_session = %{maker | credentials: other}
          assert {:ok, :ok} = P813HoldFixture.step_up(other_session, :commercial_case)

          assert submit(other_session, %{"intent" => "refresh", "state" => maker_state}).status ==
                   403

          # The maker proposes the unused component at its accepted amount.
          proposed =
            submit(maker, %{
              "intent" => "propose",
              "state" => maker_state,
              "grant_id" => g.propose,
              "component" => "#{component}",
              "amount_minor" => "1",
              "decision_id" => Ecto.UUID.generate()
            })

          proposed_body = html_response(proposed, 200)
          assert proposed_body =~ "Proposal recorded. No money or right changes"
          assert status_of(proposed_body, "case-decision-status") =~ "Proposed"

          assert [%{state: :proposed, allocation: ^component, amount_minor: accepted}] =
                   decisions(case_id)

          assert accepted == paid.accepted.terms.components[component].amount_minor
          maker_state = state(proposed_body)

          # Maker/checker: the maker can neither approve nor apply the proposal.
          for {intent, grant_id} <- [{"approve", g.self_approve}, {"apply", g.apply}] do
            refused =
              submit(maker, %{"intent" => intent, "state" => maker_state, "grant_id" => grant_id})

            assert html_response(refused, 409) =~ "Action not completed."
          end

          assert [%{state: :proposed}] = decisions(case_id)

          # The independent checker approves from their own session.
          checker_body =
            html_response(open(checker, "finance", case_id, g.check_inspect, 60), 200)

          checker_state = state(checker_body)

          approved =
            submit(checker, %{
              "intent" => "approve",
              "state" => checker_state,
              "grant_id" => g.check
            })

          approved_body = html_response(approved, 200)

          assert approved_body =~
                   "Approval recorded. Nothing changes until a separate authorised apply."

          assert status_of(approved_body, "case-decision-status") =~ "Approved"
          assert status_of(approved_body, "case-correction-status") == "No correction"

          # A stale resubmission of the same approval does not succeed twice.
          stale =
            submit(checker, %{
              "intent" => "approve",
              "state" => checker_state,
              "grant_id" => g.check
            })

          assert html_response(stale, 409) =~ "Action not completed."

          applied =
            submit(maker, %{"intent" => "apply", "state" => maker_state, "grant_id" => g.apply})

          applied_body = html_response(applied, 200)
          assert applied_body =~ "Correction applied. The refund stays owed"
          assert status_of(applied_body, "case-correction-status") == "Refund owed"
          assert status_of(applied_body, "case-outstanding") == unquote(amount)
          assert [%{state: :applied, refund_id: refund_id}] = decisions(case_id)
          maker_state = state(applied_body)

          # Closure waits for settled money and the ended right.
          early =
            submit(maker, %{"intent" => "close", "state" => maker_state, "grant_id" => g.close})

          early_body = html_response(early, 409)
          assert status_of(early_body, "case-decision-status") == "Applied"

          reconciled =
            submit(maker, %{
              "intent" => "reconcile",
              "state" => maker_state,
              "grant_id" => g.reconcile
            })

          assert html_response(reconciled, 200) =~ "Action recorded."

          refund = Ash.get!(FixtureRefund, refund_id, authorize?: false)
          assert :ok = PaidFixtureBundle.settle!(paid, refund)

          settled = submit(maker, %{"intent" => "refresh", "state" => maker_state})
          settled_body = html_response(settled, 200)
          assert status_of(settled_body, "case-correction-status") == "Refund settled"
          assert right_of(settled_body, component) == "Ended"
          refute right_of(settled_body, sibling) == "Ended"

          closed =
            submit(maker, %{
              "intent" => "close",
              "state" => state(settled_body),
              "grant_id" => g.close
            })

          closed_body = html_response(closed, 200)
          assert closed_body =~ "Case closed."
          assert status_of(closed_body, "case-decision-status") == "Closed"
          assert status_of(closed_body, "case-outstanding") == "ZAR 0.00"
          assert right_of(closed_body, sibling) == right_of(body, sibling)
          assert closed_body =~ unquote(sibling_amount)
          refute_secrets(closed_body, secrets)

          # A revoked Support grant and a logged-out Session both lose access.
          assert {:ok, %{state: :revoked}} =
                   Identity.revoke_fixture_commercial_grant(
                     issuer.credentials,
                     readers.id,
                     g.support
                   )

          assert submit(support, %{"intent" => "refresh", "state" => support_state}).status == 403
          assert :ok = Identity.logout(maker.credentials)
          assert submit(maker, %{"intent" => "refresh", "state" => maker_state}).status == 404
        end)
      end)
    after
      Process.delete(PrivilegedAccessSeam)
    end
  end

  test "the surface fails closed without CSRF, with a query, or outside a current Session" do
    P813HoldFixture.with_fixture(fn fixture ->
      Application.put_env(:new_you, :fp001_development_entry, true)
      assert html_response(get(operator_conn(fixture.actor), @path), 200) =~ "Open case"

      assert post(operator_conn(fixture.actor), @path, %{"intent" => "refresh"}).status == 403
      assert response(get(operator_conn(fixture.actor), @path <> "?case_id=x"), 404) == ""
      assert response(get(build_conn(), @path), 404) == ""

      denied = submit(fixture.actor, %{"intent" => "open", "view" => "finance"})
      assert html_response(denied, 403) =~ "Case unavailable."
      assert get_resp_header(denied, "cache-control") == ["no-store"]
      assert get_resp_header(denied, "referrer-policy") == ["no-referrer"]
      [_, csrf] = Regex.run(~r/name="_csrf_token"[^>]*value="([^"]+)"/, denied.resp_body)
      assert csrf != ""

      Application.put_env(:new_you, :fp001_development_entry, false)
      assert response(get(operator_conn(fixture.actor), @path), 404) == ""
    end)
  end

  @tag :no_database
  test "the dispatcher rejects an unprotected POST before entering the controller" do
    conn =
      Plug.Test.conn(:post, @path)
      |> Plug.Test.init_test_session(%{})
      |> NewYouWeb.RegistrationBoundary.call([])

    assert conn.status == 403
  end

  # Report any query telemetry that carries parameters or rows from this process.
  # Oban's insert notifier bypasses Repo options; its payload is only queue names.
  @oban_insert_notice "SELECT pg_notify($1, payload) FROM json_array_elements_text($2::json) AS payload"

  defp observe_queries do
    handler = {__MODULE__, make_ref()}
    test = self()

    :ok =
      :telemetry.attach(
        handler,
        [:new_you, :repo, :query],
        fn _, _, metadata, _ ->
          payload? =
            metadata.query != @oban_insert_notice and
              (metadata.params not in [[], nil] or
                 match?({:ok, %{rows: [_ | _]}}, metadata.result))

          if self() == test and payload?, do: send(test, {:payload_query, metadata.query})
        end,
        nil
      )

    handler
  end

  defp open(member, view, case_id, grant_id, offset) do
    timestamp = 1_800_000_000 + offset
    Process.put(PrivilegedAccessSeam, timestamp)

    submit(member, %{
      "intent" => "open",
      "view" => view,
      "case_id" => case_id,
      "grant_id" => grant_id,
      "password" => member.password,
      "code" => NimbleTOTP.verification_code(member.secret, time: timestamp)
    })
  end

  defp submit(member, params) do
    _ = Plug.CSRFProtection.get_csrf_token()
    csrf_state = Plug.CSRFProtection.dump_state()
    conn = Plug.Test.init_test_session(operator_conn(member), %{"_csrf_token" => csrf_state})
    post(conn, @path, Map.put(params, "_csrf_token", Plug.CSRFProtection.get_csrf_token()))
  end

  defp operator_conn(member) do
    build_conn()
    |> put_private(:plug_skip_csrf_protection, false)
    |> Plug.Test.init_test_session(%{
      identity_session_id: member.credentials.session_id,
      identity_token: member.credentials.token
    })
  end

  defp state(body) do
    [_, state] = Regex.run(~r/name="state" value="([^"]+)"/, body)
    state
  end

  defp status_of(body, id) do
    [_, text] = Regex.run(~r/id="#{id}"[^>]*>\s*([^<]*?)\s*</, body)
    text
  end

  defp right_of(body, component) do
    [_, text] =
      Regex.run(~r/id="case-component-#{component}".*?<td>\s*([^<]*?)\s*<\/td>\s*<\/tr>/s, body)

    text
  end

  defp refute_secrets(body, secrets) do
    for secret <- secrets, do: refute(body =~ secret)
  end

  defp decisions(case_id) do
    FixtureCommercialDecision
    |> Ash.Query.filter(purchase_id == ^case_id)
    |> Ash.read!(authorize?: false)
  end
end
