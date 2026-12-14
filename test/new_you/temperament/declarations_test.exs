defmodule NewYou.Temperament.DeclarationsTest do
  use ExUnit.Case, async: false

  import NewYou.Commerce.OfferFixtures
  alias NewYou.Commerce.PaidFixtureBundle
  alias NewYou.Entitlements.{AssessmentCreditEvidence, PlanRight}
  alias NewYou.Privacy.SyntheticSuppression
  alias NewYou.Proof.{P805, RecoveryScenarios}
  alias NewYou.{Identity, Repo, Temperament}
  alias NewYou.Temperament.{Declaration, ProfileSelection}
  require Ash.Query

  @denied {:error, :profile_unavailable}

  for product <- [:plan, :bundle], origin <- [:self_reported, :book_derived] do
    test "AC007/053/072/083 #{origin} on #{product} preserves every credit and requires selection" do
      with_source(unquote(product), fn party, purchase ->
        before = rights(party)
        {right_rows, credit} = before

        assert Enum.all?(
                 right_rows,
                 &(&1.purchase_id == purchase and &1.state == :held_unconsumed)
               )

        assert Enum.sort(Enum.map(right_rows, & &1.component)) ==
                 expected_components(unquote(product))

        assert credit.ordinary_state ==
                 if(unquote(product) == :plan, do: :available_unused, else: :none)

        allow(party)
        input = declaration(unquote(origin))
        credentials = party.credentials
        assert {:ok, id} = Temperament.declare(credentials, purchase, input)
        assert {:ok, ^id} = Temperament.declare(credentials, purchase, input)
        assert Temperament.selected_profile(credentials, purchase) == @denied
        operation = uuid()
        assert {:ok, ^id} = Temperament.select_profile(credentials, purchase, id, operation)
        assert {:ok, ^id} = Temperament.select_profile(credentials, purchase, id, operation)

        assert Temperament.selected_profile(credentials, purchase) ==
                 {:ok,
                  %{id: id, origin: input.origin, primary: :blue, secondary: input.secondary}}

        assert rights(party) == before
      end)
    end
  end

  test "AC001/003/057/067 deny borrowed identity, unsupported origin and ambiguous input" do
    with_source(:plan, fn party, purchase ->
      c = party.credentials
      input = declaration()
      before = rights(party)
      assert Temperament.declare(c, purchase, input) == @denied
      allow(party)
      other = verified_party()
      allow(other)
      {:ok, pmr} = Identity.self_member_reference(c)

      for actor <- [
            nil,
            %{pmr: pmr},
            other.credentials,
            %{role: :staff, account_id: party.account_id}
          ] do
        assert Temperament.declare(actor, purchase, input) == @denied
      end

      for invalid <- [
            %{input | primary: nil},
            %{input | primary: :unknown},
            %{input | secondary: :blue},
            %{input | secondary: :unknown},
            %{input | origin: :digitally_assessed},
            %{input | origin: :social_quiz},
            %{input | operation_id: input.operation_id <> "1"},
            Map.put(input, :score, 1),
            Map.put(input, :report, "forged"),
            Map.put(input, :recipient_id, other.account_id),
            Map.put(input, :dependent, true),
            Map.put(input, :household, true),
            Map.delete(input, :primary)
          ] do
        assert Temperament.declare(c, purchase, invalid) == @denied
      end

      assert rows(Declaration, party) == []
      assert rows(Declaration, other) == []
      assert {:ok, id} = Temperament.declare(c, purchase, Map.delete(input, :secondary))
      assert {:ok, ^id} = Temperament.declare(c, purchase, input)
      assert Temperament.declare(c, purchase, %{input | primary: :red}) == @denied
      assert [%{id: ^id, origin: :self_reported, primary: :blue}] = rows(Declaration, party)
      assert {:ok, []} = Ash.read(Declaration, actor: party)
      assert rights(party) == before
    end)
  end

  test "AC003 only confirmed adult individual accounts can reach a recipient session" do
    P805.with_fixture(fn ->
      for age <- [false, nil] do
        request = P805.request(%{confirmed_age_18?: age})
        assert {:error, _} = Identity.register(request)
        assert {:error, _} = Identity.authenticate_password(request.email, request.password)
      end

      assert %{credentials: %{session_id: _}} = verified_party()
    end)
  end

  test "AC002/016/078 a foreign buyer, abandoned choice and a stale replay cannot change selection" do
    P805.with_fixture(fn ->
      PaidFixtureBundle.with_paid_bundle(fn %{recipient: party, payer: payer, accepted: accepted} ->
        purchase = accepted.purchase_id
        c = party.credentials
        allow(party)
        allow(payer)
        {:ok, a} = Temperament.declare(c, purchase, declaration())
        op = uuid()
        assert {:ok, ^a} = Temperament.select_profile(c, purchase, a, op)
        {:ok, b} = Temperament.declare(c, purchase, declaration(:book_derived))
        assert {:ok, %{id: ^a}} = Temperament.selected_profile(c, purchase)
        assert Temperament.select_profile(c, purchase, b, op) == @denied
        assert Temperament.select_profile(c, purchase, uuid(), uuid()) == @denied
        assert Temperament.select_profile(c, purchase, b, nil) == @denied
        assert Temperament.declare(payer.credentials, purchase, declaration()) == @denied
        assert Temperament.select_profile(payer.credentials, purchase, b, uuid()) == @denied
        assert Temperament.selected_profile(payer.credentials, purchase) == @denied
        assert {:ok, ^b} = Temperament.select_profile(c, purchase, b, uuid())
        assert {:ok, ^a} = Temperament.select_profile(c, purchase, a, op)
        assert {:ok, %{id: ^b}} = Temperament.selected_profile(c, purchase)
        assert length(rows(Declaration, party)) == 2
        assert length(rows(ProfileSelection, party)) == 2
        assert {:ok, []} = Ash.read(ProfileSelection, actor: party)
      end)
    end)
  end

  for restriction <- [:withdrawal, :deletion] do
    test "AC036/057/070 #{restriction} erases declarations, choices and replay state without revival" do
      with_source(:plan, fn party, purchase ->
        c = party.credentials
        other = verified_party()
        prior = rights(party)

        assert {:ok, _} =
                 Temperament.review_identity_reconciliation(party.account_id, other.account_id)

        allow(party)
        input = declaration()
        op = uuid()
        {:ok, id} = Temperament.declare(c, purchase, input)
        assert {:ok, ^id} = Temperament.select_profile(c, purchase, id, op)

        assert {:error, :temperament_scope_unavailable} =
                 Temperament.review_identity_reconciliation(other.account_id, party.account_id)

        assert {:error, _} = SyntheticSuppression.withdraw_declarations(permit(party))
        assert {:ok, %{id: ^id}} = Temperament.selected_profile(c, purchase)

        for _ <- 1..2 do
          assert :ok = restrict(party, unquote(restriction))
          assert {:error, _} = SyntheticSuppression.allow_declarations(permit(party))
          assert Temperament.selected_profile(c, purchase) == @denied
          assert Temperament.select_profile(c, purchase, id, op) == @denied
          assert Temperament.declare(c, purchase, input) == @denied
          assert Temperament.declare(c, purchase, declaration()) == @denied
          assert rows(Declaration, party) == []
          assert rows(ProfileSelection, party) == []
        end

        allow(other)
        own = PaidFixtureBundle.grant_unrelated_plan!(other)
        assert Temperament.selected_profile(other.credentials, own.purchase_id) == @denied
        assert Temperament.select_profile(other.credentials, own.purchase_id, id, op) == @denied
        assert {:ok, new} = Temperament.declare(other.credentials, own.purchase_id, input)
        refute new == id
        assert rights(party) == prior
      end)
    end
  end

  test "AC017/053 a contested Plan immediately blocks its choice even with a held right and an eligible sibling" do
    with_source(:plan, fn party, first ->
      allow(party)
      c = party.credentials
      second = PaidFixtureBundle.grant_unrelated_plan!(party)
      {:ok, a} = Temperament.declare(c, first, declaration())
      {:ok, ^a} = Temperament.select_profile(c, first, a, uuid())
      input = declaration(:book_derived)
      {:ok, b} = Temperament.declare(c, second.purchase_id, input)
      assert Temperament.select_profile(c, first, b, uuid()) == @denied
      assert Temperament.declare(c, first, input) == @denied
      op = uuid()
      assert {:ok, ^b} = Temperament.select_profile(c, second.purchase_id, b, op)
      assert {:ok, %{id: ^b}} = Temperament.selected_profile(c, second.purchase_id)
      before = rights(party)
      contest(second)
      assert Temperament.selected_profile(c, second.purchase_id) == @denied
      assert Temperament.selected_profile(c, first) == @denied
      assert Temperament.declare(c, second.purchase_id, input) == @denied
      assert Temperament.select_profile(c, second.purchase_id, b, op) == @denied
      assert rights(party) == before
      assert {:ok, ^a} = Temperament.select_profile(c, first, a, uuid())
      assert {:ok, %{id: ^a}} = Temperament.selected_profile(c, first)
    end)
  end

  test "AC070 recovered credentials cannot supply a missing purpose or borrow the old session" do
    P805.with_credential_fixture(fn ->
      {request, registration} = RecoveryScenarios.account()
      {:ok, old} = Identity.authenticate_password(request.email, request.password)
      :ok = SyntheticSuppression.register(old)
      party = %{account_id: registration.account_id, credentials: old}
      {:ok, _} = set_credit(party, :none)
      plan = PaidFixtureBundle.grant_unrelated_plan!(party)
      before = rights(party)
      :ok = Identity.request_recovery(request.email, "af", operation())
      {:ok, [recovery]} = RecoveryScenarios.cases(party.account_id)
      {:ok, bearer} = RecoveryScenarios.delivery(recovery, request.email)
      assert {:ok, :accepted} = Identity.submit_recovery_proof(bearer, operation())
      password = "replacement synthetic fixture password"
      assert {:ok, :completed} = Identity.complete_recovery(bearer, password, operation())
      {:ok, fresh} = Identity.authenticate_password(request.email, password)
      assert Temperament.declare(fresh, plan.purchase_id, declaration()) == @denied
      assert rows(Declaration, party) == []
      allow(party)
      assert Temperament.declare(old, plan.purchase_id, declaration()) == @denied
      assert {:ok, _} = Temperament.declare(fresh, plan.purchase_id, declaration())
      assert rights(party) == before
    end)
  end

  test "AC043 private values and denied payloads stay out of diagnostic channels" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      input = declaration()
      c = party.credentials
      sentinel = "forbidden-" <> uuid()

      needles = [
        input.operation_id,
        Ecto.UUID.dump!(input.operation_id),
        sentinel,
        c.token,
        "book_derived"
      ]

      handler = make_ref()

      :ok =
        :telemetry.attach(
          handler,
          [:new_you, :repo, :query],
          &__MODULE__.observe/4,
          {self(), needles}
        )

      try do
        log =
          ExUnit.CaptureLog.capture_log(fn ->
            assert {:ok, id} = Temperament.declare(c, purchase, %{input | origin: :book_derived})
            assert {:ok, ^id} = Temperament.select_profile(c, purchase, id, uuid())
            assert {:ok, %{origin: :book_derived}} = Temperament.selected_profile(c, purchase)
            assert Temperament.declare(c, purchase, Map.put(input, :raw, sentinel)) == @denied
            assert Temperament.select_profile(c, purchase, uuid(), uuid()) == @denied
          end)

        assert :binary.match(log, needles) == :nomatch
        refute_received :leaked
        Repo.query!("SELECT $1::text", [sentinel], log: false)
        assert_received :leaked
      after
        :telemetry.detach(handler)
      end
    end)
  end

  def observe(_, _, metadata, {owner, needles}) do
    if self() == owner and :binary.match(:erlang.term_to_binary(metadata), needles) != :nomatch,
      do: send(owner, :leaked)
  end

  test "AC067 rejected inserts roll back and a lost acknowledgement recovers once in a fresh process" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      input = declaration()
      write = fn -> Temperament.declare(party.credentials, purchase, input) end

      P805.with_rejected_insert("temperament_declarations", fn reached ->
        assert write.() == @denied
        assert reached.()
      end)

      assert rows(Declaration, party) == []
      lose_ack(write)
      assert [%{id: id, operation_id: op}] = rows(Declaration, party)
      assert op == input.operation_id
      assert {:ok, ^id} = fresh(write)
      choice = uuid()
      select = fn -> Temperament.select_profile(party.credentials, purchase, id, choice) end

      P805.with_rejected_insert("temperament_profile_selections", fn reached ->
        assert select.() == @denied
        assert reached.()
      end)

      assert rows(ProfileSelection, party) == []
      lose_ack(select)
      assert {:ok, ^id} = fresh(select)
      assert [%{declaration_id: ^id, operation_id: ^choice}] = rows(ProfileSelection, party)
      assert :ok = restrict(party, :deletion)
      assert fresh(select) == @denied
      assert fresh(write) == @denied
      assert rows(Declaration, party) == []
    end)
  end

  defp lose_ack(write) do
    assert :discarded =
             fresh(fn ->
               {:ok, _} = write.()
               :discarded
             end)
  end

  defp fresh(callback), do: Task.await(P805.independent_fixture_task(callback), 10_000)

  defp contest(right) do
    payment = Ash.get!(NewYou.Commerce.VerifiedPayment, right.payment_id, authorize?: false)

    receipt =
      Ash.get!(NewYou.Commerce.HostedPaymentReceipt, payment.fixture_receipt_id,
        authorize?: false
      )

    data = %{
      "scope" => "newyou_dispute_fixture",
      "reference" => receipt.reference,
      "transaction" => payment.fixture_transaction_id,
      "id" => large_provider_id(),
      "amount" => 39_900,
      "currency" => "ZAR",
      "revision" => 1,
      "outcome" => "contested"
    }

    {:ok, observation} = NewYou.Commerce.FixtureDisputeEvidence.normalize_discovery(data)

    {:ok, event} =
      NewYou.Commerce.FixtureDisputeEvidence.record_discovery(
        :crypto.hash(:sha256, Jason.encode!(data)),
        observation
      )

    :ok = NewYou.Commerce.apply_fixture_dispute_receipt(event.id)
    assert {:ok, :suspend} = NewYou.Commerce.FixtureDisputes.right_effect(payment.id, :plan)
  end

  test "AC002/057 expired assurance denies a previously permitted read and replay" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      c = party.credentials
      input = declaration()
      {:ok, id} = Temperament.declare(c, purchase, input)
      op = uuid()
      assert {:ok, ^id} = Temperament.select_profile(c, purchase, id, op)
      assert {:ok, %{id: ^id}} = Temperament.selected_profile(c, purchase)
      session = Ash.get!(Identity.Session, c.session_id, authorize?: false)
      past = DateTime.add(DateTime.utc_now(), -60)
      {:ok, _} = Ash.update(session, %{idle_expires_at: past}, action: :touch, authorize?: false)
      assert Temperament.selected_profile(c, purchase) == @denied
      assert Temperament.declare(c, purchase, input) == @denied
      assert Temperament.select_profile(c, purchase, id, op) == @denied
      assert [%{id: ^id}] = rows(Declaration, party)
    end)
  end

  for operation <- [:read, :declare, :replay_selection] do
    test "AC002/057 #{operation} denies absolute session expiry while waiting for allowed Privacy" do
      with_source(:plan, fn party, purchase ->
        allow(party)
        c = party.credentials
        {:ok, id} = Temperament.declare(c, purchase, declaration())
        op = uuid()
        select = fn -> Temperament.select_profile(c, purchase, id, op) end
        assert {:ok, ^id} = select.()
        read = fn -> Temperament.selected_profile(c, purchase) end
        lock = fn -> SyntheticSuppression.declaration_status_locked(party.account_id) end
        assert {:allowed, {:ok, %{id: ^id}}} = contend(lock, read)
        declarations = rows(Declaration, party)
        selections = rows(ProfileSelection, party)

        request =
          case unquote(operation) do
            :read -> read
            :declare -> fn -> Temperament.declare(c, purchase, declaration(:book_derived)) end
            :replay_selection -> select
          end

        deadline = DateTime.add(DateTime.utc_now(:second), 3)

        assert %{num_rows: 1} =
                 Repo.query!("UPDATE sessions SET expires_at = $1 WHERE id = $2", [
                   DateTime.to_naive(deadline),
                   Ecto.UUID.dump!(c.session_id)
                 ])

        assert {:allowed, @denied} =
                 contend(lock, request, fn ->
                   now = DateTime.utc_now()
                   assert DateTime.before?(now, deadline)
                   Process.sleep(DateTime.diff(deadline, now, :millisecond) + 1)
                   refute DateTime.before?(DateTime.utc_now(), deadline)
                 end)

        assert rows(Declaration, party) == declarations
        assert rows(ProfileSelection, party) == selections
      end)
    end
  end

  test "AC036 deletion and selection roll back together and committed deletion wins over a waiting read" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      c = party.credentials
      {:ok, id} = Temperament.declare(c, purchase, declaration())
      {:ok, ^id} = Temperament.select_profile(c, purchase, id, uuid())
      read = fn -> Temperament.selected_profile(c, purchase) end

      assert {:error, _} =
               Ash.transact(Declaration, fn ->
                 :ok = restrict(party, :deletion)
                 assert rows(Declaration, party) == []
                 assert rows(ProfileSelection, party) == []
                 {:error, :rollback_disposition}
               end)

      assert {:ok, %{id: ^id}} = fresh(read)
      assert {:ok, @denied} = contend(fn -> restrict(party, :deletion) end, read)
      assert rows(Declaration, party) == []
      assert rows(ProfileSelection, party) == []
    end)
  end

  test "AC067 simultaneous identical declarations return one committed identity" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      input = declaration()
      write = fn -> Temperament.declare(party.credentials, purchase, input) end
      assert {{:ok, id}, {:ok, id}} = contend(write, write)
      assert [%{id: ^id}] = rows(Declaration, party)
    end)
  end

  for order <- [:self_first, :book_first] do
    test "AC017 independent initial choices serialize in #{order} order across Plan purchases" do
      with_source(:plan, fn party, purchase ->
        allow(party)
        c = party.credentials
        sibling = PaidFixtureBundle.grant_unrelated_plan!(party)
        {:ok, self_id} = Temperament.declare(c, purchase, declaration())
        {:ok, book_id} = Temperament.declare(c, sibling.purchase_id, declaration(:book_derived))
        choices = [{purchase, self_id}, {sibling.purchase_id, book_id}]

        [{first, a}, {last, b}] =
          if unquote(order) == :self_first, do: choices, else: Enum.reverse(choices)

        op = uuid()
        first_choice = fn -> Temperament.select_profile(c, first, a, op) end
        second_choice = fn -> Temperament.select_profile(c, last, b, uuid()) end
        assert {{:ok, ^a}, {:ok, ^b}} = contend(first_choice, second_choice)
        assert {:ok, ^a} = fresh(first_choice)
        assert [%{declaration_id: ^a}, %{declaration_id: ^b}] = rows(ProfileSelection, party)
        assert Temperament.selected_profile(c, first) == @denied
        assert {:ok, %{id: ^b}} = Temperament.selected_profile(c, last)
      end)
    end
  end

  for restriction <- [:session, :withdrawal], order <- [:restrict_first, :select_first] do
    test "AC002/057 #{restriction} versus explicit selection, #{order}" do
      with_source(:plan, fn party, purchase ->
        allow(party)
        c = party.credentials
        {:ok, id} = Temperament.declare(c, purchase, declaration())
        op = uuid()
        select = fn -> Temperament.select_profile(c, purchase, id, op) end
        revoke = fn -> restrict(party, unquote(restriction)) end

        case unquote(order) do
          :restrict_first ->
            assert {:ok, @denied} = contend(revoke, select)
            assert rows(ProfileSelection, party) == []

          :select_first ->
            assert {{:ok, ^id}, :ok} = contend(select, revoke)

            if unquote(restriction) == :session do
              assert [%{declaration_id: ^id}] = rows(ProfileSelection, party)
            else
              assert rows(ProfileSelection, party) == []
            end
        end

        assert select.() == @denied
        assert Temperament.selected_profile(c, purchase) == @denied
        assert Temperament.declare(c, purchase, declaration()) == @denied
      end)
    end
  end

  # Hold the first actual effect uncommitted until PostgreSQL identifies it as
  # the second connection's blocker. The fixture owner observes committed state.
  defp contend(first, second, while_blocked \\ fn -> :ok end) do
    parent = self()

    holder =
      P805.independent_fixture_task(fn ->
        {:ok, result} =
          Ash.transact(Declaration, fn ->
            result = first.()
            send(parent, {:held, P805.scalar("SELECT pg_backend_pid()")})

            receive do
              :commit -> result
            after
              10_000 -> raise "selection barrier timed out"
            end
          end)

        result
      end)

    assert_receive {:held, blocker}, 5_000

    contender =
      P805.independent_fixture_task(fn ->
        send(parent, {:waiting, P805.scalar("SELECT pg_backend_pid()")})
        second.()
      end)

    try do
      assert_receive {:waiting, waiter}, 5_000
      assert length(Enum.uniq([blocker, waiter, P805.scalar("SELECT pg_backend_pid()")])) == 3
      await_block(waiter, blocker, 150)
      while_blocked.()
    after
      send(holder.pid, :commit)
    end

    {Task.await(holder, 10_000), Task.await(contender, 10_000)}
  end

  defp await_block(_, _, 0), do: flunk("expected PostgreSQL contention")

  defp await_block(waiter, blocker, remaining) do
    unless P805.scalar("SELECT $2::integer = ANY(pg_blocking_pids($1))", [waiter, blocker]) do
      Process.sleep(10)
      await_block(waiter, blocker, remaining - 1)
    end
  end

  defp restrict(party, :session), do: Identity.revoke_session(party.credentials)

  defp restrict(party, :withdrawal),
    do:
      SyntheticSuppression.withdraw_declarations(
        proof(%{scope: :withdraw_declarations, subject_id: party.account_id})
      )

  defp restrict(party, :deletion),
    do:
      SyntheticSuppression.suppress(
        proof(%{scope: :completed_deletion, subject_id: party.account_id})
      )

  defp rows(resource, party) do
    resource
    |> Ash.Query.filter(recipient_id == ^party.account_id)
    |> Ash.Query.sort(:id)
    |> Ash.read!(authorize?: false)
  end

  defp permit(party), do: proof(%{scope: :allow_declarations, subject_id: party.account_id})

  defp expected_components(:plan), do: [:plan]
  defp expected_components(:bundle), do: [:assessment, :plan]

  defp with_source(product, callback) do
    P805.with_fixture(fn ->
      case product do
        :plan ->
          party = verified_party()
          assert {:ok, _} = set_credit(party, :available_unused, %{credit_id: uuid()})
          plan = PaidFixtureBundle.grant_unrelated_plan!(party)
          callback.(party, plan.purchase_id)

        :bundle ->
          PaidFixtureBundle.with_paid_bundle(fn paid ->
            callback.(paid.recipient, paid.accepted.purchase_id)
          end)
      end
    end)
  end

  defp declaration(origin \\ :self_reported) do
    %{
      operation_id: uuid(),
      origin: origin,
      primary: :blue,
      secondary: if(origin == :book_derived, do: :green)
    }
  end

  defp allow(party) do
    assert :ok = SyntheticSuppression.allow_declarations(permit(party))
  end

  defp rights(%{account_id: id}) do
    rows =
      PlanRight
      |> Ash.Query.filter(recipient_id == ^id)
      |> Ash.Query.sort(:id)
      |> Ash.read!(authorize?: false)

    {rows, Ash.get!(AssessmentCreditEvidence, id, authorize?: false)}
  end
end
