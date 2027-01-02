defmodule NewYou.Health.IntakeTest do
  use ExUnit.Case, async: false

  import NewYou.Commerce.OfferFixtures
  import NewYou.Proof.DeclarationFixtures, only: [with_source: 2, rights: 1, contend_at_commit: 2]

  alias NewYou.{Health, Repo}
  alias NewYou.Commerce.PaidFixtureBundle
  alias NewYou.Health.Assertion
  alias NewYou.Privacy.SyntheticSuppression
  alias NewYou.Proof.{FreshMix, P805, P815Port}

  require Ash.Query

  @denied {:error, :health_unavailable}
  @effective ~U[2026-12-18 10:00:00.000000Z]
  @required ~w(birth_date_marker height weight outcome weight_change pregnancy breastfeeding allergy intolerance condition medication screening symptoms activity meals frequency hunger energy sleep)a
  @optional ~w(ethical_exclusion religious_exclusion dislike preference supplement conditional_trigger conditional_detail)a

  @tag timeout: 180_000
  test "exact 19 fictional required categories, durable participation and every lone omission" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      snapshot = rights(party)
      save = fn input -> Health.record_intake_assertion(party.credentials, purchase, input) end
      progress = fn -> Health.intake_progress(party.credentials, purchase) end

      assert {:ok,
              %{
                status: :partial,
                required: @required,
                unresolved: @required,
                catalogue_version: :fixture_v1,
                fields: fields
              }} = progress.()

      assert MapSet.new(Map.keys(fields)) == MapSet.new(@required ++ @optional)
      assert fields.conditional_detail == :inactive
      assert Enum.all?(@required, &(fields[&1] == :missing))

      originals =
        Map.new(@required, fn field ->
          assert {:ok, id} = save.(answer(field, :negative))
          {field, id}
        end)

      assert {:ok, %{status: :complete, unresolved: [], fields: captured, current_ids: current}} =
               fresh(progress)

      assert Enum.all?(@required, &(captured[&1] == :negative))
      assert Enum.all?(@required, &(current[&1] == [originals[&1]]))

      # Isolate each omitted required field while all other required dispositions
      # remain complete. Retraction is a historical receipt, not erasure.
      for field <- @required do
        assert {:ok, _} = save.(retract(field, originals[field]))
        assert {:ok, %{status: :partial, unresolved: [^field], fields: state}} = fresh(progress)
        assert state[field] == :missing
        assert {:ok, _} = save.(answer(field, :present))
        assert {:ok, %{status: :complete, unresolved: []}} = progress.()
      end

      assert length(rows(party)) == 57

      assert Enum.all?(
               rows(party),
               &(&1.catalogue_version == :fixture_v1 and &1.origin == :member_reported)
             )

      assert rights(party) == snapshot
    end)
  end

  test "closed fixture vocabulary matches independent donor field and value inventory" do
    fields = @required ++ @optional
    assert NewYou.Health.IntakeCatalogue.fields() == fields

    for field <- fields,
        value <- [
          :negative,
          :present,
          :unknown,
          :not_tested,
          :prefer_not_to_answer,
          :fixture_a,
          nil
        ] do
      expected =
        value in [:negative, :present, :unknown] or
          (value == :not_tested and field == :supplement) or
          (value == :prefer_not_to_answer and field in [:allergy, :intolerance, :supplement])

      assert NewYou.Health.IntakeCatalogue.allowed_value?(field, value) == expected
    end
  end

  test "distinct category, allowed nonvalue and omission meanings never become fabricated answers" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      save = fn input -> Health.record_intake_assertion(party.credentials, purchase, input) end

      accepted = [
        {:allergy, :prefer_not_to_answer},
        {:intolerance, :unknown},
        {:ethical_exclusion, :present},
        {:religious_exclusion, :negative},
        {:dislike, :present},
        {:preference, :negative},
        {:medication, :unknown},
        {:supplement, :not_tested},
        {:height, :negative},
        {:hunger, :present}
      ]

      for {field, value} <- accepted, do: assert({:ok, _} = save.(answer(field, value)))

      rejected = [
        answer(:height, :prefer_not_to_answer),
        answer(:height, :not_tested),
        answer(:medication, :not_tested),
        answer(:not_a_field, :negative),
        answer(:birth_date_marker, ~D[1990-01-01]),
        answer(:weight, 65),
        answer(:medication, "dosage"),
        Map.put(answer(:medication, :present), :dose, "not a supported field"),
        Map.put(answer(:allergy, :present), :origin, :practitioner_verified),
        Map.put(answer(:condition, :unknown), :catalogue_version, :fixture_v2),
        Map.put(answer(:activity, :present), :effective_at, %{@effective | calendar: :wrong}),
        Enum.reduce(1..100, answer(:height, :present), &Map.put(&2, &1, nil)),
        answer(:conditional_detail, :present),
        Map.put(answer(:supplement, :unknown), :activation_id, uuid())
      ]

      before = rows(party)
      for invalid <- rejected, do: assert(save.(invalid) == @denied)
      assert rows(party) == before

      assert {:ok, %{status: :partial, fields: fields, unresolved: unresolved}} =
               Health.intake_progress(party.credentials, purchase)

      for {field, value} <- accepted, do: assert(fields[field] == value)
      assert fields.birth_date_marker == :missing
      assert fields.conditional_detail == :inactive
      assert :allergy in unresolved and :intolerance in unresolved and :medication in unresolved
      refute :supplement in unresolved
      assert Enum.all?(before, &is_atom(&1.value))
    end)
  end

  test "legacy assertion and structured fields share one operation key but never share parent scope" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      c = party.credentials

      legacy = %{
        operation_id: uuid(),
        kind: :observation,
        effective_at: @effective,
        value: :fixture_a
      }

      assert {:ok, legacy_id} = Health.record_assertion(c, purchase, legacy)
      answer = answer(:height, :present)

      assert Health.record_intake_assertion(c, purchase, %{
               answer
               | operation_id: legacy.operation_id
             }) == @denied

      assert {:ok, height_id} = Health.record_intake_assertion(c, purchase, answer)
      assert {:ok, ^height_id} = Health.record_intake_assertion(c, purchase, answer)

      assert Health.record_intake_assertion(c, purchase, %{answer | field_key: :weight}) ==
               @denied

      assert Health.record_assertion(c, purchase, %{legacy | operation_id: answer.operation_id}) ==
               @denied

      assert Health.record_assertion(
               c,
               purchase,
               %{legacy | operation_id: uuid(), kind: :correction}
               |> Map.put(:parent_id, height_id)
             ) == @denied

      assert Health.record_intake_assertion(c, purchase, correct(:height, :negative, legacy_id)) ==
               @denied

      assert Health.record_intake_assertion(c, purchase, correct(:weight, :negative, height_id)) ==
               @denied

      sibling = PaidFixtureBundle.grant_unrelated_plan!(party)

      assert Health.record_intake_assertion(
               c,
               sibling.purchase_id,
               correct(:height, :negative, height_id)
             ) == @denied

      assert {:ok, [%{id: ^legacy_id, value: :fixture_a}]} = Health.assertion_history(c, purchase)

      assert {:ok,
              %{
                fields: %{height: :present, weight: :missing},
                current_ids: %{height: [^height_id]}
              }} = Health.intake_progress(c, purchase)

      assert {:ok, %{fields: %{height: :missing}}} =
               Health.intake_progress(c, sibling.purchase_id)

      assert length(rows(party)) == 2
    end)
  end

  @tag timeout: 180_000
  test "unified fictional source limit cannot be bypassed across legacy and structured interfaces" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      c = party.credentials

      legacy = %{
        operation_id: uuid(),
        kind: :observation,
        effective_at: @effective,
        value: :fixture_a
      }

      assert {:ok, old} = Health.record_assertion(c, purchase, legacy)

      for _ <- 1..63,
          do:
            assert(
              {:ok, _} = Health.record_intake_assertion(c, purchase, answer(:height, :negative))
            )

      assert Health.record_assertion(c, purchase, %{legacy | operation_id: uuid()}) == @denied
      assert Health.record_intake_assertion(c, purchase, answer(:weight, :present)) == @denied
      assert {:ok, ^old} = Health.record_assertion(c, purchase, legacy)
      assert {:ok, [%{id: ^old}]} = Health.assertion_history(c, purchase)

      assert {:ok, %{fields: %{height: :conflict, weight: :missing}, current_ids: %{height: ids}}} =
               Health.intake_progress(c, purchase)

      assert length(ids) == 63
      assert length(rows(party)) == 64
    end)
  end

  test "competing trigger removal opens a new epoch and exact old receipt can never revive details" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      save = fn input -> Health.record_intake_assertion(party.credentials, purchase, input) end
      progress = fn -> Health.intake_progress(party.credentials, purchase) end

      assert {:ok, original} = save.(answer(:conditional_trigger, :present))
      stale = Map.put(answer(:conditional_detail, :present), :activation_id, original)
      assert {:ok, old_detail} = save.(stale)

      assert {:ok, %{activation_id: ^original, fields: %{conditional_detail: :present}}} =
               progress.()

      assert {:ok, competing} = save.(answer(:conditional_trigger, :negative))

      assert {:ok,
              %{
                activation_id: nil,
                fields: %{conditional_trigger: :conflict, conditional_detail: :inactive}
              }} = progress.()

      assert {:ok, reopened} = save.(retract(:conditional_trigger, competing))

      assert {:ok,
              %{
                activation_id: ^reopened,
                fields: %{conditional_trigger: :present, conditional_detail: :missing},
                current_ids: %{conditional_trigger: [^original]}
              } = before} = fresh(progress)

      assert {:ok, ^old_detail} = save.(stale)
      assert save.(%{stale | operation_id: uuid()}) == @denied

      assert save.(
               Map.put(
                 correct(:conditional_detail, :negative, old_detail),
                 :activation_id,
                 original
               )
             ) == @denied

      assert save.(Map.put(retract(:conditional_detail, old_detail), :activation_id, reopened)) ==
               @denied

      assert {:ok, ^before} = progress.()

      assert {:ok, fresh_detail} =
               save.(Map.put(answer(:conditional_detail, :negative), :activation_id, reopened))

      assert {:ok, replaced} = save.(correct(:conditional_trigger, :present, original))

      assert {:ok, %{activation_id: ^replaced, fields: %{conditional_detail: :missing}}} =
               progress.()

      assert save.(
               Map.put(
                 correct(:conditional_detail, :present, fresh_detail),
                 :activation_id,
                 replaced
               )
             ) == @denied

      assert {:ok, _} = save.(retract(:conditional_trigger, replaced))

      assert {:ok, %{activation_id: nil, fields: %{conditional_detail: :inactive}}} =
               fresh(progress)

      assert length(rows(party)) == 7
    end)
  end

  for order <- [:trigger_first, :detail_first] do
    test "trigger close and new detail commit in #{order} order" do
      with_source(:plan, fn party, purchase ->
        allow(party)
        save = fn input -> Health.record_intake_assertion(party.credentials, purchase, input) end
        assert {:ok, trigger} = save.(answer(:conditional_trigger, :present))
        request = Map.put(answer(:conditional_detail, :negative), :activation_id, trigger)
        close = fn -> save.(correct(:conditional_trigger, :negative, trigger)) end
        detail = fn -> save.(request) end

        case unquote(order) do
          :trigger_first ->
            assert {{:ok, _}, @denied} = contend(close, detail)
            assert length(rows(party)) == 2

          :detail_first ->
            assert {{:ok, id}, {:ok, _}} = contend(detail, close)
            assert {:ok, ^id} = fresh(detail)
            assert length(rows(party)) == 3
        end

        assert {:ok, %{activation_id: nil, fields: %{conditional_detail: :inactive}}} =
                 Health.intake_progress(party.credentials, purchase)
      end)
    end
  end

  for values <- [{:present, :negative}, {:negative, :present}, {:present, :present}] do
    test "independent observations stay unresolved for #{inspect(values)} and exact correction preserves other field" do
      with_source(:plan, fn party, purchase ->
        allow(party)
        save = fn input -> Health.record_intake_assertion(party.credentials, purchase, input) end
        {left, right} = unquote(values)
        assert {:ok, allergy} = save.(answer(:allergy, :present))

        assert {{:ok, first}, {:ok, second}} =
                 contend(fn -> save.(answer(:preference, left)) end, fn ->
                   save.(answer(:preference, right))
                 end)

        assert {:ok,
                %{
                  fields: %{preference: :conflict, allergy: :present},
                  current_ids: %{preference: [^first, ^second], allergy: [^allergy]}
                }} =
                 Health.intake_progress(party.credentials, purchase)

        assert {:ok, correction} = save.(correct(:preference, :negative, first))

        assert {:ok,
                %{
                  fields: %{preference: :conflict, allergy: :present},
                  current_ids: %{preference: [^second, ^correction]}
                }} = Health.intake_progress(party.credentials, purchase)
      end)
    end
  end

  test "two corrections to the same parent cannot silently overwrite" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      save = fn input -> Health.record_intake_assertion(party.credentials, purchase, input) end
      assert {:ok, original} = save.(answer(:medication, :unknown))

      assert {{:ok, correction}, @denied} =
               contend(fn -> save.(correct(:medication, :negative, original)) end, fn ->
                 save.(correct(:medication, :present, original))
               end)

      assert {:ok, %{fields: %{medication: :negative}, current_ids: %{medication: [^correction]}}} =
               Health.intake_progress(party.credentials, purchase)

      assert length(rows(party)) == 2
    end)
  end

  test "foreign actor/source and unadmitted Health purpose cannot read or write intake" do
    P805.with_fixture(fn ->
      PaidFixtureBundle.with_paid_bundle(fn %{recipient: party, payer: payer, accepted: accepted} ->
        purchase = accepted.purchase_id

        assert Health.record_intake_assertion(
                 party.credentials,
                 purchase,
                 answer(:height, :present)
               ) == @denied

        assert Health.intake_progress(party.credentials, purchase) == @denied
        allow(party)
        allow(payer)

        assert {:ok, _} =
                 Health.record_intake_assertion(
                   party.credentials,
                   purchase,
                   answer(:height, :present)
                 )

        assert Health.record_intake_assertion(
                 payer.credentials,
                 purchase,
                 answer(:height, :negative)
               ) == @denied

        assert Health.intake_progress(payer.credentials, purchase) == @denied
        assert Health.intake_progress(party.credentials, uuid()) == @denied
        assert rows(payer) == []
      end)
    end)
  end

  for order <- [:suppression_first, :write_first] do
    test "terminal suppression and structured owner acceptance serialize #{order}" do
      with_source(:plan, fn party, purchase ->
        allow(party)
        snapshot = rights(party)

        legacy = %{
          operation_id: uuid(),
          kind: :observation,
          effective_at: @effective,
          value: :fixture_a
        }

        assert {:ok, _} = Health.record_assertion(party.credentials, purchase, legacy)
        input = answer(:height, :present)
        save = fn -> Health.record_intake_assertion(party.credentials, purchase, input) end

        suppress = fn ->
          SyntheticSuppression.suppress(
            proof(%{scope: :completed_deletion, subject_id: party.account_id})
          )
        end

        case unquote(order) do
          :suppression_first -> assert {:ok, @denied} = contend(suppress, save)
          :write_first -> assert {{:ok, _}, :ok} = contend(save, suppress)
        end

        assert rows(party) == []
        assert Health.record_intake_assertion(party.credentials, purchase, input) == @denied
        assert Health.intake_progress(party.credentials, purchase) == @denied
        assert Health.record_assertion(party.credentials, purchase, legacy) == @denied
        assert rights(party) == snapshot
      end)
    end
  end

  test "separate Health-purpose withdrawal erases structured and legacy without touching declaration history" do
    with_source(:plan, fn party, purchase ->
      allow(party)

      assert :ok =
               SyntheticSuppression.allow_declarations(
                 proof(%{scope: :allow_declarations, subject_id: party.account_id})
               )

      declaration = %{operation_id: uuid(), origin: :self_reported, primary: :blue}

      assert {:ok, declaration_id} =
               NewYou.Temperament.declare(party.credentials, purchase, declaration)

      legacy = %{
        operation_id: uuid(),
        kind: :observation,
        effective_at: @effective,
        value: :fixture_a
      }

      assert {:ok, _} = Health.record_assertion(party.credentials, purchase, legacy)
      trigger = answer(:conditional_trigger, :present)
      assert {:ok, epoch} = Health.record_intake_assertion(party.credentials, purchase, trigger)
      detail = Map.put(answer(:conditional_detail, :negative), :activation_id, epoch)
      assert {:ok, _} = Health.record_intake_assertion(party.credentials, purchase, detail)

      assert :ok =
               SyntheticSuppression.withdraw_health_storage(
                 proof(%{scope: :withdraw_health_storage, subject_id: party.account_id})
               )

      assert rows(party) == []
      assert Health.record_intake_assertion(party.credentials, purchase, trigger) == @denied
      assert Health.record_intake_assertion(party.credentials, purchase, detail) == @denied
      assert Health.intake_progress(party.credentials, purchase) == @denied

      assert {:ok, ^declaration_id} =
               NewYou.Temperament.declare(party.credentials, purchase, declaration)
    end)
  end

  test "fixture-only database constraints reject wrong field/pin/token and foreign activation" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      save = fn input -> Health.record_intake_assertion(party.credentials, purchase, input) end
      assert {:ok, observed} = save.(answer(:height, :present))
      assert {:ok, trigger} = save.(answer(:conditional_trigger, :present))
      # Exact direct schema probe; only field differs from the parent identity.
      wrong_field =
        assert_raise Postgrex.Error, fn ->
          Repo.query!(
            """
            INSERT INTO health_assertions
              (recipient_id,purchase_id,right_id,payment_id,operation_id,kind,value,parent_id,effective_at,version,field_key,catalogue_version)
            SELECT recipient_id,purchase_id,right_id,payment_id,uuid_generate_v7(),'correction','present',id,effective_at,3,'weight',catalogue_version
            FROM health_assertions WHERE id=$1
            """,
            [Ecto.UUID.dump!(observed)]
          )
        end

      assert %{code: :foreign_key_violation, constraint: "health_assertions_parent_id_fkey"} =
               wrong_field.postgres

      bad_token =
        assert_raise Postgrex.Error, fn ->
          Repo.query!(
            """
            INSERT INTO health_assertions
              (recipient_id,purchase_id,right_id,payment_id,operation_id,kind,value,effective_at,version,field_key,catalogue_version)
            SELECT recipient_id,purchase_id,right_id,payment_id,uuid_generate_v7(),'observation','not_tested',effective_at,3,'height',catalogue_version
            FROM health_assertions WHERE id=$1
            """,
            [Ecto.UUID.dump!(observed)]
          )
        end

      assert %{code: :check_violation, constraint: "health_assertion_catalogue_shape"} =
               bad_token.postgres

      sibling = PaidFixtureBundle.grant_unrelated_plan!(party)

      assert Health.record_intake_assertion(
               party.credentials,
               sibling.purchase_id,
               Map.put(answer(:conditional_detail, :present), :activation_id, trigger)
             ) == @denied

      wrong_activation =
        assert_raise Postgrex.Error, fn ->
          Repo.query!(
            """
            INSERT INTO health_assertions
              (recipient_id,purchase_id,right_id,payment_id,operation_id,kind,value,effective_at,version,field_key,catalogue_version,activation_id)
            SELECT recipient_id,$2,$3,$4,uuid_generate_v7(),'observation','present',effective_at,3,'conditional_detail',catalogue_version,id
            FROM health_assertions WHERE id=$1
            """,
            [
              Ecto.UUID.dump!(trigger),
              Ecto.UUID.dump!(sibling.purchase_id),
              Ecto.UUID.dump!(sibling.id),
              Ecto.UUID.dump!(sibling.payment_id)
            ]
          )
        end

      assert %{code: :foreign_key_violation, constraint: "health_assertions_activation_id_fkey"} =
               wrong_activation.postgres

      assert length(rows(party)) == 2
    end)
  end

  @tag timeout: 180_000
  test "rejected insert and actual BEAM loss before/after commit preserve exact participation and replay" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      input = answer(:height, :unknown)
      save = fn -> Health.record_intake_assertion(party.credentials, purchase, input) end

      P805.with_rejected_insert("health_assertions", fn reached ->
        assert save.() == @denied
        assert reached.()
      end)

      assert rows(party) == []

      assert %{status: :interrupted, cleanup: :confirmed} =
               restart(party, purchase, input, "before")

      assert rows(party) == []

      assert %{status: :interrupted, cleanup: :confirmed} =
               restart(party, purchase, input, "after")

      assert [%{id: id, known_at: known}] = rows(party)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               restart(party, purchase, input, "retry")

      assert [%{id: ^id, known_at: ^known}] = rows(party)

      assert {:ok,
              %{fields: %{height: :unknown}, current_ids: %{height: [^id]}, status: :partial}} =
               Health.intake_progress(party.credentials, purchase)
    end)
  end

  defp answer(field, value),
    do: %{
      operation_id: uuid(),
      kind: :observation,
      field_key: field,
      catalogue_version: :fixture_v1,
      value: value,
      effective_at: @effective
    }

  defp correct(field, value, parent),
    do: %{answer(field, value) | kind: :correction} |> Map.put(:parent_id, parent)

  defp retract(field, parent),
    do: %{answer(field, nil) | kind: :retraction} |> Map.put(:parent_id, parent)

  defp allow(party),
    do:
      assert(
        :ok =
          SyntheticSuppression.allow_health_storage(
            proof(%{scope: :allow_health_storage, subject_id: party.account_id})
          )
      )

  defp rows(party),
    do:
      Assertion
      |> Ash.Query.filter(recipient_id == ^party.account_id)
      |> Ash.Query.sort(:version)
      |> Ash.read!(authorize?: false)

  defp fresh(callback), do: Task.await(P805.independent_fixture_task(callback), 10_000)

  defp contend(first, second) do
    holder = fn barrier ->
      {:ok, result} =
        Ash.transact(Assertion, fn ->
          r = first.()
          barrier.()
          r
        end)

      result
    end

    contend_at_commit(holder, second)
  end

  defp restart(party, purchase, input, cut) do
    {program, args} =
      FreshMix.command(["run", "--no-compile", "test/proof/well608_intake_restart.exs"])

    payload =
      Jason.encode!(%{
        credentials: party.credentials,
        purchase: purchase,
        operation: input.operation_id,
        effective: input.effective_at,
        cut: cut,
        fixture_key:
          Base.encode64(Application.fetch_env!(:new_you, :identity_token_signing_secret))
      })

    P815Port.run(program, args, payload, 60_000)
  end
end
