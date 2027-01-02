defmodule NewYou.Health.AssertionsTest do
  use ExUnit.Case, async: false

  import NewYou.Commerce.OfferFixtures

  import NewYou.Proof.DeclarationFixtures,
    only: [with_source: 2, rights: 1, contest: 1, contend_at_commit: 2]

  alias NewYou.{Health, Identity, Repo}
  alias NewYou.Commerce.PaidFixtureBundle
  alias NewYou.Health.Assertion
  alias NewYou.Privacy.SyntheticSuppression
  alias NewYou.Proof.{FreshMix, P805, P815Port}
  require Ash.Query

  @denied {:error, :health_unavailable}
  @effective ~U[2026-12-18 10:00:00.000000Z]

  test "current original TEST source and separate Health purpose record exactly one original replay" do
    with_source(:plan, fn party, purchase ->
      input = assertion()
      before_rights = rights(party)
      assert Health.record_assertion(party.credentials, purchase, input) == @denied
      assert Health.assertion_history(party.credentials, purchase) == @denied
      assert :ok = permit(party, :allow_declarations)
      assert Health.record_assertion(party.credentials, purchase, input) == @denied
      allow(party)
      assert {:ok, []} = Health.assertion_history(party.credentials, purchase)
      assert {:ok, id} = Health.record_assertion(party.credentials, purchase, input)
      assert {:ok, ^id} = Health.record_assertion(party.credentials, purchase, input)

      assert {:ok,
              [
                %{
                  id: ^id,
                  origin: :member_reported,
                  version: 1,
                  effective_at: effective,
                  known_at: known
                }
              ]} =
               Health.assertion_history(party.credentials, purchase)

      assert DateTime.compare(effective, @effective) == :eq
      assert DateTime.after?(known, effective)

      assert [
               %{
                 id: ^id,
                 operation_id: operation,
                 recipient_id: recipient,
                 purchase_id: ^purchase,
                 right_id: right,
                 payment_id: payment
               }
             ] = rows(party)

      assert operation == input.operation_id
      assert recipient == party.account_id

      assert Enum.any?(
               elem(before_rights, 0),
               &(&1.component == :plan and &1.id == right and &1.payment_id == payment)
             )

      assert rights(party) == before_rights
    end)
  end

  test "foreign payer, missing or forged input, private actions and wrong source deny without accepting facts" do
    P805.with_fixture(fn ->
      PaidFixtureBundle.with_paid_bundle(fn %{
                                              recipient: party,
                                              payer: foreign,
                                              accepted: accepted
                                            } ->
        purchase = accepted.purchase_id
        allow(party)
        allow(foreign)
        input = assertion()

        for actor <- [nil, foreign.credentials, %{account_id: party.account_id}, %{role: :staff}] do
          assert Health.record_assertion(actor, purchase, input) == @denied
          assert Health.assertion_history(actor, purchase) == @denied
        end

        for invalid <- [
              Map.put(input, :origin, :practitioner_verified),
              Map.put(input, :recipient_id, foreign.account_id),
              Map.put(input, :payment_id, uuid()),
              Map.put(input, :known_at, @effective),
              Map.put(input, :version, 9),
              %{input | operation_id: input.operation_id <> "bad"},
              %{input | value: "not-a-fixture-value"},
              %{input | value: nil},
              %{input | effective_at: "not-a-timestamp"},
              %{input | effective_at: %{@effective | calendar: :arbitrary_calendar}},
              %{input | effective_at: %{@effective | month: 99}},
              %{input | effective_at: %{@effective | microsecond: {-1, 6}}},
              Enum.reduce(1..100, input, &Map.put(&2, &1, nil)),
              Map.put(input, :parent_id, uuid()),
              Map.delete(input, :kind)
            ] do
          assert Health.record_assertion(party.credentials, purchase, invalid) == @denied
        end

        assert Health.record_assertion(party.credentials, uuid(), input) == @denied
        assert rows(party) == []
        assert rows(foreign) == []
        assert {:ok, id} = Health.record_assertion(party.credentials, purchase, input)
        assert {:ok, []} = Ash.read(Assertion, actor: party)

        [row] = rows(party)

        attrs =
          row
          |> Map.take([
            :recipient_id,
            :right_id,
            :purchase_id,
            :payment_id,
            :kind,
            :value,
            :effective_at
          ])
          |> Map.put(:operation_id, uuid())
          |> Map.put(:version, 2)

        assert {:error, _} = Ash.create(Assertion, attrs, action: :record, actor: party)
        assert {:error, _} = Ash.destroy(row, action: :erase, actor: party)
        assert [%{id: ^id}] = rows(party)
      end)
    end)
  end

  test "the fixed TEST-only history boundary rejects overflow without truncation or changed replay" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      input = assertion()
      credentials = party.credentials
      assert {:ok, id} = Health.record_assertion(credentials, purchase, input)

      for _ <- 2..64,
          do: assert({:ok, _} = Health.record_assertion(credentials, purchase, assertion()))

      assert {:ok, records} = Health.assertion_history(credentials, purchase)
      assert length(records) == 64
      assert hd(records).id == id
      assert Enum.map(records, & &1.version) == Enum.to_list(1..64)
      assert Health.record_assertion(credentials, purchase, assertion()) == @denied
      assert {:ok, ^id} = Health.record_assertion(credentials, purchase, input)
      assert {:ok, ^records} = Health.assertion_history(credentials, purchase)
    end)
  end

  test "independent observations and a bounded correction/retraction chain preserve history" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      input = assertion()
      credentials = party.credentials
      assert {:ok, first} = Health.record_assertion(credentials, purchase, input)

      assert Health.record_assertion(credentials, purchase, %{input | value: :fixture_b}) ==
               @denied

      assert {:ok, second} =
               Health.record_assertion(credentials, purchase, %{input | operation_id: uuid()})

      refute first == second
      correction = %{assertion(:fixture_b) | kind: :correction} |> Map.put(:parent_id, first)
      assert {:ok, corrected} = Health.record_assertion(credentials, purchase, correction)
      assert {:ok, ^corrected} = Health.record_assertion(credentials, purchase, correction)

      assert Health.record_assertion(credentials, purchase, %{correction | operation_id: uuid()}) ==
               @denied

      retraction =
        %{assertion() | kind: :retraction, value: nil} |> Map.put(:parent_id, corrected)

      assert {:ok, retracted} = Health.record_assertion(credentials, purchase, retraction)

      assert Health.record_assertion(credentials, purchase, %{
               correction
               | operation_id: uuid(),
                 parent_id: retracted
             }) == @denied

      assert {:ok,
              [
                %{id: ^first, kind: :observation, value: :fixture_a, version: 1, parent_id: nil},
                %{id: ^second, kind: :observation, value: :fixture_a, version: 2},
                %{
                  id: ^corrected,
                  kind: :correction,
                  value: :fixture_b,
                  parent_id: ^first,
                  version: 3
                },
                %{
                  id: ^retracted,
                  kind: :retraction,
                  value: nil,
                  parent_id: ^corrected,
                  version: 4
                }
              ]} = Health.assertion_history(credentials, purchase)

      sibling = PaidFixtureBundle.grant_unrelated_plan!(party)

      assert Health.record_assertion(credentials, sibling.purchase_id, %{
               correction
               | operation_id: uuid(),
                 parent_id: second
             }) == @denied

      assert {:ok, [_, _, _, _]} = Health.assertion_history(credentials, purchase)
      assert {:ok, []} = Health.assertion_history(credentials, sibling.purchase_id)
    end)
  end

  test "separate simultaneous observations serialize and the same operation converges" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      input = assertion()
      write = fn -> Health.record_assertion(party.credentials, purchase, input) end
      assert {{:ok, id}, {:ok, id}} = contend(write, write)
      assert [%{id: ^id, version: 1}] = rows(party)

      first = fn ->
        Health.record_assertion(party.credentials, purchase, assertion(:fixture_b))
      end

      second = fn ->
        Health.record_assertion(party.credentials, purchase, assertion(:fixture_a))
      end

      assert {{:ok, second_id}, {:ok, third_id}} = contend(first, second)

      assert [
               %{id: ^id, version: 1},
               %{id: ^second_id, version: 2, value: :fixture_b},
               %{id: ^third_id, version: 3, value: :fixture_a}
             ] =
               rows(party)
    end)
  end

  for restriction <- [:withdrawal, :deletion], order <- [:restriction_first, :write_first] do
    test "#{restriction} and first Health write serialize, #{order}" do
      with_source(:plan, fn party, purchase ->
        allow(party)
        assert :ok = permit(party, :allow_declarations)
        declaration = %{operation_id: uuid(), origin: :self_reported, primary: :blue}

        assert {:ok, declaration_id} =
                 NewYou.Temperament.declare(party.credentials, purchase, declaration)

        baseline = rights(party)
        input = assertion()
        write = fn -> Health.record_assertion(party.credentials, purchase, input) end
        restrict = fn -> restrict(party, unquote(restriction)) end

        case unquote(order) do
          :restriction_first -> assert {:ok, @denied} = contend(restrict, write)
          :write_first -> assert {{:ok, _id}, :ok} = contend(write, restrict)
        end

        assert rows(party) == []
        assert :ok = restrict.()
        assert {:error, _} = permit(party, :allow_health_storage)
        assert @denied = fresh(write)
        assert @denied = Health.assertion_history(party.credentials, purchase)
        assert rights(party) == baseline

        if unquote(restriction) == :withdrawal do
          assert {:ok, ^declaration_id} =
                   NewYou.Temperament.declare(party.credentials, purchase, declaration)
        else
          assert {:error, :profile_unavailable} =
                   NewYou.Temperament.declare(party.credentials, purchase, declaration)
        end
      end)
    end
  end

  test "rollback of terminal Privacy restriction retains the accepted fact; commit deletes whole chain" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      input = assertion()
      assert {:ok, parent} = Health.record_assertion(party.credentials, purchase, input)
      correction = %{assertion(:fixture_b) | kind: :correction} |> Map.put(:parent_id, parent)
      assert {:ok, child} = Health.record_assertion(party.credentials, purchase, correction)

      assert {:error, _} =
               Ash.transact(Assertion, fn ->
                 assert :ok = restrict(party, :withdrawal)
                 assert rows(party) == []
                 {:error, :rollback}
               end)

      assert [%{id: ^parent}, %{id: ^child}] = fresh(fn -> rows(party) end)
      assert :ok = restrict(party, :withdrawal)
      assert rows(party) == []
      assert Health.record_assertion(party.credentials, purchase, input) == @denied
    end)
  end

  test "session revocation and current Plan restriction deny current history and exact replay" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      input = assertion()
      assert {:ok, id} = Health.record_assertion(party.credentials, purchase, input)
      [right] = Enum.filter(elem(rights(party), 0), &(&1.component == :plan))
      contest(right)
      assert Health.assertion_history(party.credentials, purchase) == @denied
      assert Health.record_assertion(party.credentials, purchase, input) == @denied
      sibling = PaidFixtureBundle.grant_unrelated_plan!(party)
      assert {:ok, []} = Health.assertion_history(party.credentials, sibling.purchase_id)
      assert :ok = Identity.revoke_session(party.credentials)
      assert Health.assertion_history(party.credentials, sibling.purchase_id) == @denied
      assert [%{id: ^id}] = rows(party)
    end)
  end

  test "the new owner's empty observation is stale after a committed first write" do
    with_source(:plan, fn party, purchase ->
      other = verified_party()
      allow(party)
      write = fn -> Health.record_assertion(party.credentials, purchase, assertion()) end

      # Identity's actual apply already holds its pair's sorted Account locks.
      # The real Plan source necessarily means Commerce/Entitlements are nonempty;
      # isolate Health's owner review here, not a fabricated full Identity approval.
      review = fn ->
        {:ok, result} =
          Ash.transact(Identity.Account, fn ->
            ids = Enum.sort([party.account_id, other.account_id])

            {:ok, [_, _]} =
              Identity.Account
              |> Ash.Query.filter(id in ^ids)
              |> Ash.Query.sort(:id)
              |> Ash.Query.lock(:for_update)
              |> Ash.read(authorize?: false)

            {:review, Health.review_identity_reconciliation(party.account_id, other.account_id)}
          end)

        result
      end

      assert {:review, {:ok, %{"policy" => "empty_health_scope"}}} = review.()
      assert {{:review, {:ok, _}}, {:ok, id}} = contend(review, write)
      assert {:review, {:error, :health_scope_unavailable}} = review.()

      assert {:error, :health_scope_unavailable} =
               Health.review_identity_reconciliation(other.account_id, party.account_id)

      assert [%{id: ^id}] = rows(party)
    end)
  end

  test "a committed write first denies the waiting owner review under actual Account locks" do
    with_source(:plan, fn party, purchase ->
      other = verified_party()
      allow(party)
      write = fn -> Health.record_assertion(party.credentials, purchase, assertion()) end

      review = fn ->
        {:ok, result} =
          Ash.transact(Identity.Account, fn ->
            ids = Enum.sort([party.account_id, other.account_id])

            {:ok, [_, _]} =
              Identity.Account
              |> Ash.Query.filter(id in ^ids)
              |> Ash.Query.sort(:id)
              |> Ash.Query.lock(:for_update)
              |> Ash.read(authorize?: false)

            {:review, Health.review_identity_reconciliation(party.account_id, other.account_id)}
          end)

        result
      end

      assert {{:ok, id}, {:review, {:error, :health_scope_unavailable}}} = contend(write, review)
      assert [%{id: ^id}] = rows(party)
    end)
  end

  test "database rejects mismatched exact parent payment and malformed synthetic purpose" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      assert {:ok, parent} = Health.record_assertion(party.credentials, purchase, assertion())
      # Explicit isolated schema probes; the only differing causal field is
      # payment_id. These fail at the actual FK/CHECK, not an unrelated policy.
      foreign =
        assert_raise Postgrex.Error, fn ->
          Repo.query!(
            """
            INSERT INTO health_assertions
              (recipient_id,purchase_id,right_id,payment_id,operation_id,kind,value,parent_id,effective_at,version)
            SELECT recipient_id,purchase_id,right_id,$2,uuid_generate_v7(),'correction','fixture_b',id,effective_at,2
            FROM health_assertions WHERE id=$1
            """,
            [Ecto.UUID.dump!(parent), Ecto.UUID.dump!(uuid())]
          )
        end

      assert %{code: :foreign_key_violation, constraint: "health_assertions_parent_id_fkey"} =
               foreign.postgres

      assert [%{id: ^parent}] = rows(party)

      invalid =
        assert_raise Postgrex.Error, fn ->
          Repo.query!(
            "UPDATE privacy_synthetic_deletion_scopes SET health_storage_purpose='bogus' WHERE subject_id=$1",
            [Ecto.UUID.dump!(party.account_id)]
          )
        end

      assert %{
               code: :check_violation,
               constraint: "privacy_synthetic_health_storage_purpose_shape"
             } = invalid.postgres

      assert {:ok, [%{id: ^parent}]} = Health.assertion_history(party.credentials, purchase)

      assert {:ok, %{declaration_purpose: :unset, health_storage_purpose: :allowed}} =
               Ash.get(NewYou.Privacy.SyntheticDeletionScope, party.account_id, authorize?: false)
    end)
  end

  test "actual rejected insert rolls back and an acknowledged-lost result recovers once" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      input = assertion()
      write = fn -> Health.record_assertion(party.credentials, purchase, input) end

      P805.with_rejected_insert("health_assertions", fn reached ->
        assert write.() == @denied
        assert reached.()
      end)

      assert rows(party) == []

      assert :discarded =
               fresh(fn ->
                 {:ok, _} = write.()
                 :discarded
               end)

      assert [%{id: id, known_at: known}] = rows(party)
      assert {:ok, ^id} = fresh(write)
      assert [%{id: ^id, known_at: ^known}] = rows(party)
    end)
  end

  @tag timeout: 180_000
  test "real BEAM loss before versus after commit and fresh restart retain exact provenance" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      input = assertion()

      assert %{status: :interrupted, cleanup: :confirmed} =
               restart(party, purchase, input, "before")

      assert rows(party) == []

      assert %{status: :interrupted, cleanup: :confirmed} =
               restart(party, purchase, input, "after")

      assert [%{id: id, known_at: known}] = rows(party)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               restart(party, purchase, input, "retry")

      assert [%{id: ^id, known_at: ^known}] = rows(party)
      assert :ok = restrict(party, :deletion)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               restart(party, purchase, input, "denied")

      assert rows(party) == []
    end)
  end

  test "raw rejected payload, credentials and private source facts stay outside ordinary diagnostics" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      input = assertion(:fixture_b)
      sentinel = "fixture-forbidden-" <> uuid()

      needles = [
        input.operation_id,
        Ecto.UUID.dump!(input.operation_id),
        sentinel,
        party.credentials.token,
        "fixture_b"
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
        logs =
          ExUnit.CaptureLog.capture_log(fn ->
            assert {:ok, id} = Health.record_assertion(party.credentials, purchase, input)
            assert {:ok, ^id} = Health.record_assertion(party.credentials, purchase, input)
            assert {:ok, [%{id: ^id}]} = Health.assertion_history(party.credentials, purchase)

            assert Health.record_assertion(
                     party.credentials,
                     purchase,
                     Map.put(input, :raw, sentinel)
                   ) == @denied
          end)

        assert :binary.match(logs, needles) == :nomatch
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

  defp assertion(value \\ :fixture_a),
    do: %{operation_id: uuid(), kind: :observation, effective_at: @effective, value: value}

  defp rows(party) do
    Assertion
    |> Ash.Query.filter(recipient_id == ^party.account_id)
    |> Ash.Query.sort(:version)
    |> Ash.read!(authorize?: false)
  end

  defp allow(party), do: assert(:ok = permit(party, :allow_health_storage))

  defp permit(party, scope) do
    signed = proof(%{scope: scope, subject_id: party.account_id})
    apply(SyntheticSuppression, scope, [signed])
  end

  defp restrict(party, :withdrawal), do: permit(party, :withdraw_health_storage)

  defp restrict(party, :deletion),
    do:
      SyntheticSuppression.suppress(
        proof(%{scope: :completed_deletion, subject_id: party.account_id})
      )

  defp fresh(callback), do: Task.await(P805.independent_fixture_task(callback), 10_000)

  defp contend(first, second) do
    holder = fn barrier ->
      {:ok, result} =
        Ash.transact(Assertion, fn ->
          first_result = first.()
          barrier.()
          first_result
        end)

      result
    end

    contend_at_commit(holder, second)
  end

  defp restart(party, purchase, input, cut) do
    {program, args} =
      FreshMix.command(["run", "--no-compile", "test/proof/well605_health_restart.exs"])

    payload =
      Jason.encode!(%{
        purchase: purchase,
        cut: cut,
        credentials: party.credentials,
        operation: input.operation_id,
        effective: input.effective_at,
        fixture_key:
          Base.encode64(Application.fetch_env!(:new_you, :identity_token_signing_secret))
      })

    P815Port.run(program, args, payload, 60_000)
  end
end
