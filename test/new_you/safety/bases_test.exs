defmodule NewYou.Safety.BasesTest do
  use ExUnit.Case, async: false

  import NewYou.Commerce.OfferFixtures

  import NewYou.Proof.DeclarationFixtures,
    only: [with_source: 2, rights: 1, contest: 1, contend_at_commit: 2, contend_at_commit: 3]

  alias NewYou.{Health, Safety, Repo, Identity}
  alias NewYou.Health.Assertion
  alias NewYou.Safety.EvidenceBasis
  alias NewYou.Commerce.PaidFixtureBundle
  alias NewYou.Privacy.SyntheticSuppression
  alias NewYou.Proof.{FreshMix, P805, P815Port}
  require Ash.Query

  @denied {:error, :safety_unavailable}
  @effective ~U[2026-12-18 10:00:00.000000Z]

  test "independent purpose and nonempty exact Health lineage are necessary; no evaluator or new paid effect" do
    with_source(:plan, fn party, purchase ->
      credentials = party.credentials
      before = rights(party)
      assert @denied = Safety.basis_candidate(credentials, purchase)
      assert :ok = permit(party, :allow_health_storage)
      assert {:ok, _} = write(party, purchase, answer(:height, :unknown))
      assert @denied = Safety.basis_candidate(credentials, purchase)

      assert {:ok, {:observed, {:error, :health_unavailable}}} =
               Ash.transact(Assertion, fn ->
                 {:observed, Health.locked_synthetic_safety_basis(credentials, purchase)}
               end)

      assert :ok = permit(party, :allow_safety_preparation)

      assert {:error, :health_unavailable} =
               Health.locked_synthetic_safety_basis(credentials, purchase)

      assert {:ok, pin} = Safety.basis_candidate(credentials, purchase)
      assert pin == expected_pin(purchase)
      assert Map.keys(pin) |> Enum.sort() == [:catalogue_version, :digest, :revision]
      assert @denied = Safety.current_basis(credentials, purchase)

      assert @denied =
               Safety.retain_basis(
                 credentials,
                 purchase,
                 Map.put(pin, :recipient_id, party.account_id)
               )

      assert {:ok, %{receipt_id: id, evaluator: :unavailable, status: :current} = receipt} =
               Safety.retain_basis(credentials, purchase, pin)

      assert map_size(receipt) == 3
      assert {:ok, ^receipt} = fresh(fn -> Safety.current_basis(credentials, purchase) end)
      assert {:ok, ^receipt} = Safety.retain_basis(credentials, purchase, pin)
      assert [%{id: ^id}] = rows(party)
      assert rights(party) == before
      refute function_exported?(Safety, :admit, 2)
      refute function_exported?(Safety, :evaluate, 2)
    end)
  end

  test "each accepted correction/retraction/conflict/activation changes exact current pin, including stale old history" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      source = party.credentials
      assert {:ok, parent} = write(party, purchase, answer(:height, :present))
      {:ok, first} = Safety.basis_candidate(source, purchase)

      assert {:ok, %{receipt_id: original, status: :current, evaluator: :unavailable}} =
               Safety.retain_basis(source, purchase, first)

      assert {:ok, correction} = write(party, purchase, correct(:height, :negative, parent))
      {:ok, second} = Safety.basis_candidate(source, purchase)
      assert second.revision > first.revision and second.digest != first.digest
      assert second == expected_pin(purchase)
      assert @denied = Safety.current_basis(source, purchase)

      assert {:ok, %{receipt_id: ^original, status: :historical, evaluator: :unavailable}} =
               Safety.retain_basis(source, purchase, first)

      assert @denied =
               Safety.retain_basis(source, purchase, %{first | digest: String.duplicate("a", 64)})

      assert {:ok, _} = write(party, purchase, answer(:height, :negative))
      {:ok, conflict} = Safety.basis_candidate(source, purchase)
      assert conflict.digest != second.digest
      assert {:ok, %{fields: %{height: :conflict}}} = Health.intake_progress(source, purchase)
      assert {:ok, _} = write(party, purchase, retract(:height, correction))
      {:ok, retracted} = Safety.basis_candidate(source, purchase)
      assert retracted.digest != conflict.digest
      assert {:ok, trigger} = write(party, purchase, answer(:conditional_trigger, :present))
      {:ok, epoch} = Safety.basis_candidate(source, purchase)
      assert epoch.digest != retracted.digest

      assert {:ok, _} =
               write(
                 party,
                 purchase,
                 Map.put(answer(:conditional_detail, :present), :activation_id, trigger)
               )

      {:ok, detail} = Safety.basis_candidate(source, purchase)
      assert detail.digest != epoch.digest
      assert {:ok, _} = write(party, purchase, correct(:conditional_trigger, :negative, trigger))
      {:ok, closed} = Safety.basis_candidate(source, purchase)
      assert closed.digest != detail.digest and closed == expected_pin(purchase)
      assert @denied = Safety.retain_basis(source, purchase, detail)

      assert {:ok, %{receipt_id: latest, status: :current}} =
               Safety.retain_basis(source, purchase, closed)

      assert latest != original

      assert {:ok, %{receipt_id: ^latest, evaluator: :unavailable}} =
               Safety.current_basis(source, purchase)

      assert length(rows(party)) == 2
    end)
  end

  test "same surviving trigger with a new activation epoch makes prior Safety basis historical only" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      credentials = party.credentials
      before_rights = rights(party)
      progress = fn -> Health.intake_progress(credentials, purchase) end

      assert {:ok, original} = write(party, purchase, answer(:conditional_trigger, :present))
      stale = Map.put(answer(:conditional_detail, :present), :activation_id, original)
      assert {:ok, old_detail} = write(party, purchase, stale)
      assert {:ok, first} = Safety.basis_candidate(credentials, purchase)

      assert {:ok, %{receipt_id: old_receipt, status: :current, evaluator: :unavailable}} =
               Safety.retain_basis(credentials, purchase, first)

      assert {:ok, competing} = write(party, purchase, answer(:conditional_trigger, :negative))

      assert {:ok, %{activation_id: nil, fields: %{conditional_trigger: :conflict}}} =
               progress.()

      assert {:ok, unretained} = Safety.basis_candidate(credentials, purchase)
      assert unretained.revision > first.revision and unretained.digest != first.digest

      assert {:ok, reopened} = write(party, purchase, retract(:conditional_trigger, competing))

      assert {:ok,
              %{
                activation_id: ^reopened,
                current_ids: %{conditional_trigger: [^original]},
                fields: %{conditional_trigger: :present, conditional_detail: :missing}
              } = before_replay} = fresh(progress)

      assert {:ok, next} = Safety.basis_candidate(credentials, purchase)
      assert next.revision > unretained.revision and next.digest != unretained.digest
      assert next.digest != first.digest and next == expected_pin(purchase)
      assert @denied = Safety.current_basis(credentials, purchase)

      assert {:ok, %{receipt_id: ^old_receipt, status: :historical, evaluator: :unavailable}} =
               Safety.retain_basis(credentials, purchase, first)

      assert @denied = Safety.retain_basis(credentials, purchase, unretained)
      assert {:ok, ^old_detail} = write(party, purchase, stale)

      assert {:error, :health_unavailable} =
               write(party, purchase, %{stale | operation_id: uuid()})

      assert {:ok, ^before_replay} = fresh(progress)
      assert {:ok, ^next} = Safety.basis_candidate(credentials, purchase)

      assert {:ok,
              %{receipt_id: new_receipt, status: :current, evaluator: :unavailable} = receipt} =
               Safety.retain_basis(credentials, purchase, next)

      refute new_receipt == old_receipt
      assert {:ok, ^receipt} = fresh(fn -> Safety.current_basis(credentials, purchase) end)
      assert {:ok, ^receipt} = Safety.retain_basis(credentials, purchase, next)
      assert length(rows(party)) == 2
      assert rights(party) == before_rights
    end)
  end

  test "empty and other source/actor, wrong purpose, stale canonical session and invalid pin denied" do
    P805.with_fixture(fn ->
      PaidFixtureBundle.with_paid_bundle(fn %{recipient: party, payer: payer, accepted: accepted} ->
        allow(party)
        allow(payer)
        purchase = accepted.purchase_id
        assert @denied = Safety.basis_candidate(party.credentials, purchase)
        assert {:ok, _} = write(party, purchase, answer(:height, :present))
        {:ok, pin} = Safety.basis_candidate(party.credentials, purchase)
        assert @denied = Safety.basis_candidate(payer.credentials, purchase)
        assert @denied = Safety.retain_basis(payer.credentials, purchase, pin)
        sibling = PaidFixtureBundle.grant_unrelated_plan!(party)
        assert @denied = Safety.basis_candidate(party.credentials, sibling.purchase_id)
        assert {:ok, _} = write(party, sibling.purchase_id, answer(:height, :present))
        assert @denied = Safety.retain_basis(party.credentials, sibling.purchase_id, pin)
        assert @denied = Safety.retain_basis(party.credentials, purchase, %{pin | digest: "bad"})
        assert @denied = Safety.retain_basis(party.credentials, purchase, %{pin | revision: 0})
        assert {:ok, _} = Safety.retain_basis(party.credentials, purchase, pin)
        assert :ok = Identity.revoke_session(party.credentials)
        assert @denied = Safety.basis_candidate(party.credentials, purchase)
        assert @denied = Safety.current_basis(party.credentials, purchase)
        assert @denied = Safety.retain_basis(party.credentials, purchase, pin)
      end)
    end)
  end

  test "current Plan restriction denies existing basis read and replay without promoting evidence" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      assert {:ok, _} = write(party, purchase, answer(:height, :present))
      {:ok, pin} = Safety.basis_candidate(party.credentials, purchase)
      assert {:ok, %{receipt_id: id}} = Safety.retain_basis(party.credentials, purchase, pin)
      [right] = Enum.filter(elem(rights(party), 0), &(&1.component == :plan))
      contest(right)
      assert @denied = Safety.basis_candidate(party.credentials, purchase)
      assert @denied = Safety.current_basis(party.credentials, purchase)
      assert @denied = Safety.retain_basis(party.credentials, purchase, pin)
      assert [%{id: ^id}] = rows(party)
    end)
  end

  for order <- [:capture_first, :edit_first] do
    test "Health edit and exact basis retention serialize #{order}" do
      with_source(:plan, fn party, purchase ->
        allow(party)
        assert {:ok, _} = write(party, purchase, answer(:height, :present))
        {:ok, pin} = Safety.basis_candidate(party.credentials, purchase)
        capture = fn -> Safety.retain_basis(party.credentials, purchase, pin) end
        edit = fn -> write(party, purchase, answer(:weight, :present)) end

        case unquote(order) do
          :capture_first ->
            assert {{:ok, %{receipt_id: id, status: :current}}, {:ok, _}} = contend(capture, edit)
            assert [%{id: ^id}] = rows(party)
            assert {:ok, %{receipt_id: ^id, status: :historical}} = capture.()

          :edit_first ->
            assert {{:ok, _}, @denied} = contend(edit, capture)
            assert rows(party) == []
        end

        assert @denied = Safety.current_basis(party.credentials, purchase)
        {:ok, newer} = Safety.basis_candidate(party.credentials, purchase)
        assert newer.digest != pin.digest
      end)
    end

    test "Health edit and current receipt read serialize #{order}" do
      with_source(:plan, fn party, purchase ->
        allow(party)
        assert {:ok, _} = write(party, purchase, answer(:height, :present))
        {:ok, pin} = Safety.basis_candidate(party.credentials, purchase)
        assert {:ok, %{receipt_id: id}} = Safety.retain_basis(party.credentials, purchase, pin)
        observe = fn -> Safety.current_basis(party.credentials, purchase) end
        edit = fn -> write(party, purchase, answer(:weight, :present)) end

        case unquote(order) do
          :capture_first ->
            assert {{:ok, %{receipt_id: ^id, status: :current}}, {:ok, _}} =
                     contend(observe, edit)

          :edit_first ->
            assert {{:ok, _}, @denied} = contend(edit, observe)
        end

        assert @denied = observe.()
        assert [%{id: ^id}] = rows(party)
      end)
    end
  end

  for action <- [:retain, :current] do
    test "final canonical session recheck denies expiry while actual Safety query waits #{action}" do
      with_source(:plan, fn party, purchase ->
        allow(party)
        assert {:ok, _} = write(party, purchase, answer(:height, :present))
        {:ok, pin} = Safety.basis_candidate(party.credentials, purchase)

        request =
          case unquote(action) do
            :retain ->
              fn -> Safety.retain_basis(party.credentials, purchase, pin) end

            :current ->
              assert {:ok, _} = Safety.retain_basis(party.credentials, purchase, pin)
              fn -> Safety.current_basis(party.credentials, purchase) end
          end

        prior = rows(party)
        deadline = DateTime.add(DateTime.utc_now(:second), 4)

        assert %{num_rows: 1} =
                 Repo.query!(
                   "UPDATE sessions SET expires_at=$1 WHERE id=$2",
                   [DateTime.to_naive(deadline), Ecto.UUID.dump!(party.credentials.session_id)]
                 )

        holder = fn barrier ->
          {:ok, :locked} =
            Ash.transact(EvidenceBasis, fn ->
              Repo.query!("LOCK TABLE safety_evidence_bases IN ACCESS EXCLUSIVE MODE")
              barrier.()
              :locked
            end)

          :locked
        end

        # The independent actual table lock is reached only after Health,
        # source, current session and both purpose checks. Release when the
        # actual absolute deadline has elapsed, not after an arbitrary sleep.
        assert {:locked, @denied} =
                 contend_at_commit(holder, request, fn ->
                   now = DateTime.utc_now()
                   assert DateTime.before?(now, deadline)
                   Process.sleep(DateTime.diff(deadline, now, :millisecond) + 1)
                   refute DateTime.before?(DateTime.utc_now(), deadline)
                 end)

        assert rows(party) == prior
      end)
    end
  end

  test "same basis concurrent retention deduplicates exact ID and committed receipt" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      assert {:ok, _} = write(party, purchase, answer(:height, :unknown))
      {:ok, pin} = Safety.basis_candidate(party.credentials, purchase)
      capture = fn -> Safety.retain_basis(party.credentials, purchase, pin) end
      assert {{:ok, %{receipt_id: id}}, {:ok, %{receipt_id: id}}} = contend(capture, capture)
      assert [%{id: ^id}] = rows(party)
    end)
  end

  for restriction <- [:withdraw_safety_preparation, :withdraw_health_storage, :completed_deletion],
      order <- [:capture_first, :withdraw_first] do
    test "terminal #{restriction} and retention serialize #{order}" do
      with_source(:plan, fn party, purchase ->
        allow(party)
        assert {:ok, _} = write(party, purchase, answer(:height, :present))
        {:ok, pin} = Safety.basis_candidate(party.credentials, purchase)
        capture = fn -> Safety.retain_basis(party.credentials, purchase, pin) end
        terminal = fn -> permit(party, unquote(restriction)) end

        case unquote(order) do
          :capture_first -> assert {{:ok, %{status: :current}}, :ok} = contend(capture, terminal)
          :withdraw_first -> assert {:ok, @denied} = contend(terminal, capture)
        end

        assert rows(party) == []
        assert @denied = capture.()
        assert @denied = Safety.basis_candidate(party.credentials, purchase)
        assert @denied = Safety.current_basis(party.credentials, purchase)
        assert {:error, _} = permit(party, :allow_safety_preparation)

        if unquote(restriction) == :withdraw_safety_preparation do
          assert {:ok, %{fields: %{height: :present}}} =
                   Health.intake_progress(party.credentials, purchase)
        else
          assert {:error, :health_unavailable} =
                   Health.intake_progress(party.credentials, purchase)
        end
      end)
    end
  end

  test "terminal rollback preserves both owners then committed Health withdrawal erases both" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      assert {:ok, _} = write(party, purchase, answer(:height, :present))
      {:ok, pin} = Safety.basis_candidate(party.credentials, purchase)
      assert {:ok, %{receipt_id: id}} = Safety.retain_basis(party.credentials, purchase, pin)

      assert {:error, _} =
               Ash.transact(EvidenceBasis, fn ->
                 assert :ok = permit(party, :withdraw_health_storage)
                 assert rows(party) == []

                 assert {:error, :health_unavailable} =
                          Health.intake_progress(party.credentials, purchase)

                 {:error, :rollback}
               end)

      assert {:ok, %{receipt_id: ^id}} =
               fresh(fn -> Safety.current_basis(party.credentials, purchase) end)

      assert {:ok, %{fields: %{height: :present}}} =
               Health.intake_progress(party.credentials, purchase)

      assert :ok = permit(party, :withdraw_health_storage)
      assert rows(party) == []
    end)
  end

  for order <- [:review_first, :receipt_first] do
    test "Safety empty owner review and receipt serialize with actual sorted Account locks #{order}" do
      with_source(:plan, fn party, purchase ->
        other = verified_party()
        allow(party)
        assert {:ok, _} = write(party, purchase, answer(:height, :present))
        {:ok, pin} = Safety.basis_candidate(party.credentials, purchase)
        capture = fn -> Safety.retain_basis(party.credentials, purchase, pin) end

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

              {:review, Safety.review_identity_reconciliation(party.account_id, other.account_id)}
            end)

          result
        end

        # Actual paid source already makes the full Identity estate nonempty;
        # this isolates the real additional Safety owner review/lock behavior.
        case unquote(order) do
          :review_first ->
            assert {{:review, {:ok, %{"policy" => "empty_safety_scope"}}}, {:ok, _}} =
                     contend(review, capture)

          :receipt_first ->
            assert {{:ok, _}, {:review, {:error, :safety_scope_unavailable}}} =
                     contend(capture, review)
        end

        assert {:error, :safety_scope_unavailable} =
                 Safety.review_identity_reconciliation(other.account_id, party.account_id)
      end)
    end
  end

  test "database refuses malformed or conflicting basis revision and immutable update" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      assert {:ok, _} = write(party, purchase, answer(:height, :present))
      {:ok, pin} = Safety.basis_candidate(party.credentials, purchase)

      assert {:ok, %{source: exact_source}} =
               Health.intake_fixture_context(party.credentials, purchase)

      # Ordinary policy must deny a genuinely valid-shaped new receipt; an
      # invalid empty changeset would not distinguish policy from validation.
      assert {:error, %Ash.Error.Forbidden{}} =
               Ash.create(EvidenceBasis, Map.merge(exact_source, pin),
                 action: :retain,
                 actor: party
               )

      assert rows(party) == []

      assert {:ok, %{receipt_id: id}} = Safety.retain_basis(party.credentials, purchase, pin)
      assert [%{id: ^id}] = rows(party)
      # A forbidden ordinary read is filtered by this Ash read policy. It
      # reveals none of the actual retained owner row, rather than an error.
      assert {:ok, []} = Ash.read(EvidenceBasis, actor: party)
      assert [%{id: ^id}] = rows(party)

      assert {:error,
              %Postgrex.Error{
                postgres: %{constraint: "privacy_synthetic_safety_preparation_shape"}
              }} =
               Repo.query(
                 "UPDATE privacy_synthetic_deletion_scopes SET safety_preparation_purpose='invalid' WHERE subject_id=$1",
                 [Ecto.UUID.dump!(party.account_id)],
                 log: false
               )

      binary_id = Ecto.UUID.dump!(id)

      for {offset, digest, constraint} <- [
            {0, pin.digest, "safety_evidence_bases_exact_basis_revision_index"},
            {0, String.duplicate("a", 64), "safety_evidence_basis_current_pin"},
            {1, "invalid", "safety_evidence_basis_shape"}
          ] do
        assert {:error, %Postgrex.Error{postgres: %{constraint: ^constraint}}} =
                 Repo.query(
                   """
                   INSERT INTO safety_evidence_bases(id, recipient_id, purchase_id, right_id, payment_id, catalogue_version, revision, digest, known_at)
                   SELECT gen_random_uuid(), recipient_id, purchase_id, right_id, payment_id, catalogue_version, revision + $2, $3, known_at
                   FROM safety_evidence_bases WHERE id = $1
                   """,
                   [binary_id, offset, digest],
                   log: false
                 )
      end

      assert {:error, %Postgrex.Error{postgres: %{code: :raise_exception}}} =
               Repo.query(
                 "UPDATE safety_evidence_bases SET revision=revision+1 WHERE id=$1",
                 [binary_id],
                 log: false
               )

      assert [%{id: ^id, revision: revision, digest: digest}] = rows(party)
      assert revision == pin.revision and digest == pin.digest
    end)
  end

  test "database rejects invented wrong-source and never-retained historical pin, and terminal purpose cannot reopen" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      assert {:ok, _} = write(party, purchase, answer(:height, :present))
      assert {:ok, %{source: source}} = Health.intake_fixture_context(party.credentials, purchase)
      {:ok, old} = Safety.basis_candidate(party.credentials, purchase)

      for key <- [:recipient_id, :purchase_id, :right_id, :payment_id] do
        assert {:error,
                %Postgrex.Error{postgres: %{constraint: "safety_evidence_basis_current_pin"}}} =
                 raw_basis_insert(Map.put(source, key, uuid()), old)
      end

      assert {:ok, _} = write(party, purchase, answer(:weight, :present))

      assert {:error,
              %Postgrex.Error{postgres: %{constraint: "safety_evidence_basis_current_pin"}}} =
               raw_basis_insert(source, old)

      assert @denied = Safety.retain_basis(party.credentials, purchase, old)
      assert rows(party) == []

      {:ok, current} = Safety.basis_candidate(party.credentials, purchase)
      assert {:ok, _} = Safety.retain_basis(party.credentials, purchase, current)
      assert :ok = permit(party, :withdraw_safety_preparation)

      assert {:error,
              %Postgrex.Error{
                postgres: %{constraint: "privacy_synthetic_safety_preparation_monotone"}
              }} =
               Repo.query(
                 "UPDATE privacy_synthetic_deletion_scopes SET safety_preparation_purpose='allowed' WHERE subject_id=$1",
                 [Ecto.UUID.dump!(party.account_id)],
                 log: false
               )

      assert {:error,
              %Postgrex.Error{postgres: %{constraint: "safety_evidence_basis_current_pin"}}} =
               raw_basis_insert(source, current)

      assert @denied = Safety.retain_basis(party.credentials, purchase, current)
      assert rows(party) == []

      assert {:ok, %{fields: %{height: :present}}} =
               Health.intake_progress(party.credentials, purchase)

      assert :ok = permit(party, :withdraw_health_storage)

      assert {:error,
              %Postgrex.Error{
                postgres: %{constraint: "privacy_synthetic_safety_preparation_monotone"}
              }} =
               Repo.query(
                 "UPDATE privacy_synthetic_deletion_scopes SET health_storage_purpose='allowed' WHERE subject_id=$1",
                 [Ecto.UUID.dump!(party.account_id)],
                 log: false
               )
    end)
  end

  defp raw_basis_insert(source, pin) do
    ids =
      Enum.map(
        [:recipient_id, :purchase_id, :right_id, :payment_id],
        &Ecto.UUID.dump!(Map.fetch!(source, &1))
      )

    Repo.query(
      """
      INSERT INTO safety_evidence_bases(id,recipient_id,purchase_id,right_id,payment_id,catalogue_version,revision,digest)
      VALUES(gen_random_uuid(),$1,$2,$3,$4,'fixture_v1',$5,$6)
      """,
      ids ++ [pin.revision, pin.digest],
      log: false
    )
  end

  @tag timeout: 180_000
  test "actual rejected insert and BEAM pre/postcommit interruption preserve exact receipt replay" do
    with_source(:plan, fn party, purchase ->
      allow(party)
      assert {:ok, _} = write(party, purchase, answer(:height, :unknown))
      {:ok, pin} = Safety.basis_candidate(party.credentials, purchase)

      P805.with_rejected_insert("safety_evidence_bases", fn reached ->
        assert @denied = Safety.retain_basis(party.credentials, purchase, pin)
        assert reached.()
      end)

      assert rows(party) == []

      assert %{status: :interrupted, cleanup: :confirmed} =
               restart(party, purchase, pin, "before")

      assert rows(party) == []
      assert %{status: :interrupted, cleanup: :confirmed} = restart(party, purchase, pin, "after")
      assert [%{id: id, known_at: known}] = rows(party)

      assert %{status: :ok, marker: :s1_completed, cleanup: :confirmed} =
               restart(party, purchase, pin, "retry")

      assert [%{id: ^id, known_at: ^known}] = rows(party)

      assert {:ok, %{receipt_id: ^id, status: :current, evaluator: :unavailable}} =
               Safety.current_basis(party.credentials, purchase)
    end)
  end

  defp expected_pin(purchase) do
    result =
      Repo.query!(
        "SELECT version, id::text FROM health_assertions WHERE purchase_id=$1 AND catalogue_version='fixture_v1' ORDER BY version",
        [Ecto.UUID.dump!(purchase)],
        log: false
      )

    rows = result.rows

    digest_input = [
      "newyou-synthetic-intake-basis-v1\n",
      Enum.intersperse(
        Enum.map(rows, fn [version, id] -> [Integer.to_string(version), ":", id] end),
        "\n"
      )
    ]

    %{
      catalogue_version: :fixture_v1,
      revision: rows |> List.last() |> hd(),
      digest: :crypto.hash(:sha256, digest_input) |> Base.encode16(case: :lower)
    }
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

  defp write(party, purchase, event),
    do: Health.record_intake_assertion(party.credentials, purchase, event)

  defp allow(party) do
    assert :ok = permit(party, :allow_health_storage)
    assert :ok = permit(party, :allow_safety_preparation)
  end

  defp permit(party, :completed_deletion),
    do:
      SyntheticSuppression.suppress(
        proof(%{scope: :completed_deletion, subject_id: party.account_id})
      )

  defp permit(party, scope),
    do: apply(SyntheticSuppression, scope, [proof(%{scope: scope, subject_id: party.account_id})])

  defp rows(party),
    do:
      EvidenceBasis
      |> Ash.Query.filter(recipient_id == ^party.account_id)
      |> Ash.Query.sort(revision: :asc)
      |> Ash.read!(authorize?: false)

  defp fresh(callback), do: Task.await(P805.independent_fixture_task(callback), 10_000)

  defp contend(first, second) do
    holder = fn barrier ->
      {:ok, result} =
        Ash.transact(EvidenceBasis, fn ->
          result = first.()
          barrier.()
          result
        end)

      result
    end

    contend_at_commit(holder, second)
  end

  defp restart(party, purchase, pin, cut) do
    {program, args} =
      FreshMix.command(["run", "--no-compile", "test/proof/well614_safety_restart.exs"])

    payload =
      Jason.encode!(%{
        credentials: party.credentials,
        purchase: purchase,
        pin: pin,
        cut: cut,
        fixture_key:
          Base.encode64(Application.fetch_env!(:new_you, :identity_token_signing_secret))
      })

    P815Port.run(program, args, payload, 60_000)
  end
end
