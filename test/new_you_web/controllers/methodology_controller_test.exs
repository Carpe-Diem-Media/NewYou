defmodule NewYouWeb.MethodologyControllerTest do
  use ExUnit.Case, async: false
  import NewYou.CandidateFixtures
  alias NewYou.Proof.P805
  alias NewYou.Temperament
  alias NewYou.Identity.IdentityGrant

  test "AC051/055 copy is bound to both historical sources and separate TEST approval" do
    root = "docs/delivery/content-evidence/copy/evidence/"
    packet = File.read!(root <> "FP003_METHODOLOGY_OPERATOR_COPY_APPROVED_v0.1.0.json")
    assert hash(packet) == "19dc04bf5d94ef4ebd3df8dea6e3d6df57b286740d14562d391095722014cc81"
    approval = Jason.decode!(packet)

    for {name, digest} <- approval["source_candidate"]["files_sha256"] do
      source = File.read!(root <> "sources/" <> name)
      assert hash(source) == digest

      if String.ends_with?(name, ".json") do
        assert Jason.decode!(source)["copy_items"] == approval["copy_items"]
      end
    end

    for item <- approval["copy_items"], locale <- ~w(en af) do
      assert hash(item[locale]["text"]) == item[locale]["sha256"]
    end
  end

  test "AC001/004/005/018/034/042/051/063/076/081 actual scoped lifecycle and exact preview" do
    fixture(fn f ->
      author = session(f.writer)
      reviewer = session(f.methodology)
      publisher = session(f.publisher)
      empty = open(author, :author)
      assert text(empty) =~ "No versions"
      create = form(empty, "create")
      first = post(author, create)
      digest = text(first, "#digest")
      assert byte_size(digest) == 64
      assert text(post(author, create), "#digest") == digest

      for scope <- ~w(methodology content en af editorial)a do
        page = open(reviewer, scope)
        assert text(page, "#review-input") =~ if(scope == :af, do: "Toets", else: "Test")
        assert text(page, "#digest") == digest
        assert text(open(publisher, :publish)) =~ "Required approval missing"
        refute open(publisher, :publish).resp_body =~ ~s(id="publish")
        review = form(page, "record")
        assert post(author, review).status == 403
        recorded = post(reviewer, review)
        assert text(recorded) =~ "Review recorded"
        approval = form(recorded, "approve")
        assert text(post(reviewer, approval)) =~ "Approval recorded"
        refute text(post(reviewer, approval)) =~ "The action failed"
      end

      pre = open(publisher, :publish)
      publish = form(pre, "publish")
      assert post(publisher, Map.put(publish, "role", "author")).status == 403
      assert {:error, _} = Temperament.eligible_version(f.author.id, "en")
      published = post(publisher, publish)
      assert text(published) =~ "Eligible for synthetic test use"
      assert text(post(publisher, publish)) =~ "Publication recorded"

      assert {:ok, %{binding: %{digest: ^digest}}} =
               Temperament.eligible_version(f.author.id, "af")

      preview = form(published, "preview-action")
      assert text(post(publisher, preview), "#preview") =~ "One"
      assert post(publisher, preview, "af").status == 403
      af = open(publisher, :publish, "af")
      af_text = text(post(publisher, form(af, "preview-action"), "af"), "#preview")
      assert af_text =~ "Toets"
      refute af_text =~ "One"
      next = post(author, form(first, "successor"))
      refute text(next, "#digest") == digest
      assert text(post(author, form(next, "version-1")), "#digest") == digest
      retired = post(publisher, form(published, "retire"))
      assert text(retired) =~ "Retired"
      assert text(post(publisher, preview), "#preview") == ""
      assert text(post(publisher, form(retired, "withdraw"))) =~ "Withdrawn"
      assert text(post(publisher, publish)) =~ "Withdrawn"
      assert {:error, _} = Temperament.eligible_version(f.author.id, "en")
    end)
  end

  test "AC001/033/042/055 revoked actor and stale locale never receive an approved preview" do
    fixture(fn f ->
      c = approved(f, package())
      assert {:ok, _} = Temperament.publish_candidate(f.publisher, c)
      s = session(f.publisher)
      page = open(s, :publish)
      assert Plug.Conn.get_resp_header(page, "cache-control") == ["no-store"]
      assert page.assigns == %{}
      refute page.resp_body =~ f.publisher.grant_id
      refute page.resp_body =~ f.author.id
      preview = form(page, "preview-action")
      assert post(s, Map.delete(preview, "_csrf_token")).status == 403
      assert post(s, %{preview | "intent" => "latest"}).status == 403
      assert get(s, "de").status == 404
      assert get(%{}, "en").status == 403
      revoke(f.af, f.signer)
      stale = post(s, preview)
      assert text(stale) =~ "Not eligible for current use"
      assert text(stale, "#preview") == ""
      revoke(f.publisher, f.signer)
      assert post(s, preview).status == 403
      assert get(s, "en").status == 403
    end)
  end

  test "AC042/049 exact disclosure requires committed admission before returning any payload" do
    fixture(fn f ->
      c = approved(f, package())
      assert {:ok, _} = Temperament.publish_candidate(f.publisher, c)
      s = session(f.publisher)
      preview = form(open(s, :publish), "preview-action")

      P805.with_rejected_insert("audit_assessment_disclosures", fn reached ->
        denied = post(s, preview)
        assert reached.()
        assert denied.status == 403
        refute denied.resp_body =~ "One"
      end)

      assert text(post(s, preview), "#preview") =~ "One"
      require Ash.Query

      assert [event] =
               Ash.Query.filter(NewYou.Audit.AssessmentDisclosure, candidate_id == ^c.id)
               |> Ash.read!(authorize?: false)

      assert event.grant_id == f.publisher.grant_id
      assert event.digest == c.digest
      assert event.locale == "en"
      assert event.field_set == :approved_preview
      assert text(open(session(f.en), :en, "af")) =~ "Die goedgekeurde"
    end)
  end

  test "AC081 unconfirmed response after review commit recovers the exact decision" do
    fixture(fn f ->
      {:ok, c} = Temperament.create_candidate(f.writer, package(), Ecto.UUID.generate())
      s = session(f.methodology)
      review = form(open(s, :methodology), "record")

      P805.with_rejected_insert("audit_assessment_disclosures", fn reached ->
        response = post(s, review)
        assert reached.()
        assert response.status == 503
        assert text(response) =~ "The outcome has not been confirmed"
        refute response.resp_body =~ "Review recorded"
      end)

      recovered = open(s, :methodology)
      assert text(recovered, "#digest") == c.digest
      assert text(recovered) =~ "Review recorded"
      assert text(post(s, form(recovered, "approve"))) =~ "Approval recorded"
    end)
  end

  test "AC076 earlier versions remain reachable through bounded discovery" do
    fixture(fn f ->
      for version <- 1..21 do
        assert {:ok, _} =
                 Temperament.create_candidate(f.writer, package(version), Ecto.UUID.generate())
      end

      s = session(f.writer)
      page = open(s, :author)
      second = post(s, form(page, "version-2"))
      first = post(s, form(second, "version-1"))
      {:ok, digest} = Temperament.CandidatePackage.validate(package())
      assert text(first, "#digest") == digest
      refute first.resp_body =~ ~s(id="successor")
    end)
  end

  test "AC005 stale first-create cannot silently create a successor" do
    fixture(fn f ->
      s = session(f.writer)
      stale = form(open(s, :author), "create")
      first = post(s, form(open(s, :author), "create"))
      post(s, stale)
      assert text(open(s, :author), "#digest") == text(first, "#digest")
    end)
  end

  test "AC042/081 Audit denial rolls back and a lost publication response recovers on read" do
    fixture(fn f ->
      c = approved(f, package())
      s = session(f.publisher)
      action = form(open(s, :publish), "publish")

      P805.with_rejected_insert("audit_assessment_publications", fn reached ->
        failed = post(s, action)
        assert reached.()
        assert text(failed) =~ "The action failed"
        assert text(failed) =~ "Not published"
      end)

      assert {:error, _} = Temperament.eligible_version(f.author.id, "en")
      _discarded = post(s, action)
      assert text(open(s, :publish)) =~ "Eligible for synthetic test use"
      assert {:ok, %{binding: ^c}} = Temperament.eligible_version(f.author.id, "en")
    end)
  end

  test "AC033/018 PostgreSQL orders exact operator preview against withdrawal in both directions" do
    for first <- [:read, :withdraw] do
      fixture(fn f ->
        c = approved(f, package())
        assert {:ok, _} = Temperament.publish_candidate(f.publisher, c)
        access = Map.put(f.publisher, :scope, :publish)
        read = fn -> Temperament.Operator.read(access, Map.delete(c, :reviews), "en", :status) end
        withdraw = fn -> Temperament.withdraw_candidate(f.publisher, c) end

        if first == :read do
          assert {{:ok, %{preview: true}}, {:ok, :withdrawn}} =
                   NewYou.Proof.DeclarationFixtures.contend(read, withdraw)
        else
          assert {{:ok, :withdrawn}, {:ok, %{preview: false, state: :withdrawn}}} =
                   NewYou.Proof.DeclarationFixtures.contend(withdraw, read)
        end

        assert {:ok, %{preview: false}} = read.()
      end)
    end
  end

  defp hash(bytes), do: :crypto.hash(:sha256, bytes) |> Base.encode16(case: :lower)
  defp fixture(fun), do: P805.with_credential_fixture(fn -> fun.(with_publisher(parties())) end)

  defp revoke(access, signer) do
    Ash.get!(IdentityGrant, access.grant_id, authorize?: false)
    |> Ash.update!(%{actor_id: signer.id, reason_code: :security_review},
      action: :revoke,
      authorize?: false
    )
  end

  defp session(%{credentials: c}) do
    Plug.CSRFProtection.get_csrf_token()

    %{
      identity_session_id: c.session_id,
      identity_token: c.token,
      _csrf_token: Plug.CSRFProtection.dump_state()
    }
  end

  defp open(s, scope, locale \\ "en"), do: post(s, form(get(s, locale), "open-#{scope}"), locale)
  defp get(s, locale), do: request(s, :get, locale, %{})
  defp post(s, params, locale \\ "en"), do: request(s, :post, locale, params)

  defp request(s, method, locale, params) do
    Plug.Test.conn(method, "/operations/methodology/" <> locale, params)
    |> Plug.Test.init_test_session(s)
    |> Plug.Conn.put_private(:plug_skip_csrf_protection, false)
    |> NewYouWeb.Endpoint.call([])
  end

  defp form(page, id) do
    assert page.status == 200

    for key <- ~w(_csrf_token intent), into: %{} do
      [value] = controls(page, "##{id} input[name=#{key}]") |> LazyHTML.attribute("value")
      {key, value}
    end
  end

  defp controls(page, selector),
    do: page.resp_body |> LazyHTML.from_document() |> LazyHTML.query(selector)

  defp text(page, selector \\ "main"),
    do: controls(page, selector) |> LazyHTML.text() |> String.trim()
end
