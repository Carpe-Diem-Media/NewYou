defmodule NewYou.Temperament.ExternalAssessmentSourceTest do
  use ExUnit.Case, async: false

  alias NewYou.{Temperament, Content.AssessmentReview}
  alias NewYou.Proof.P805
  alias NewYou.Temperament.{Candidate, CandidatePackage, CandidateReview, PresentedQuestions}
  import NewYou.CandidateFixtures
  require Ash.Query

  @registry :external_assessment_source_receipts
  @invalid {:error, :invalid_candidate}
  @denied {:error, :unavailable}
  @axes ~w(axis_w axis_x axis_y axis_z)

  setup do
    previous = Application.fetch_env(:new_you, @registry)
    Application.delete_env(:new_you, @registry)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:new_you, @registry, value)
        :error -> Application.delete_env(:new_you, @registry)
      end
    end)

    :ok
  end

  test "only independently registered exact external source and synthetic owner bind the method" do
    {subject, method} = external_fixture()
    owner = uuid()
    digest = hash(subject)
    method_digest = hash(method)

    assert @invalid == CandidatePackage.validate(subject)
    assert @invalid == CandidatePackage.validate_application(subject, owner)

    register(subject, owner)
    assert {:ok, ^digest} = CandidatePackage.validate_application(subject, owner)

    assert {:ok,
            %{
              method: ^method,
              method_pin: %{id: "fictional_package", version: 1, digest: ^method_digest}
            }} =
             CandidatePackage.scoring_method(subject, owner)

    assert @invalid == CandidatePackage.scoring_method(subject, uuid())
    edited = put_in(subject["af"]["q1"]["text"], "Other fictional source")
    assert @invalid == CandidatePackage.validate_application(edited, owner)
    assert @invalid == CandidatePackage.validate_application(%{subject | "version" => 2}, owner)
    assert @invalid == CandidatePackage.validate_application(%{subject | "receipt" => %{}}, owner)

    Application.delete_env(:new_you, @registry)
    assert @invalid == CandidatePackage.scoring_method(subject, owner)
    assert {:ok, neutral_digest} = CandidatePackage.validate(package())
    assert {:ok, ^neutral_digest} = CandidatePackage.validate_application(package(), owner)

    assert {:ok, %{method: neutral, method_pin: %{digest: pin}}} =
             CandidatePackage.scoring_method(package(), owner)

    assert hash(neutral) == pin
    assert neutral.id == "neutral-test-v1"
  end

  test "matching configured digest cannot authorize malformed source or unsupported semantics" do
    {subject, _method} = external_fixture()
    owner = uuid()

    malformed = [
      put_in(subject["questions"]["q1"]["weight"], 2),
      put_in(subject["questions"]["q1"]["options"]["o1"]["contributions"], %{"axis_w" => 2}),
      put_in(subject["questions"]["q1"]["options"]["o1"]["contributions"], %{"axis_x" => 1}),
      put_in(subject["af"]["q1"]["options"]["o1"]["meaning"], "other"),
      put_in(subject["af"]["q1"]["text"], String.duplicate("x", 1025)),
      put_in(subject["receipt"]["method_digest"], String.duplicate("f", 64)),
      put_in(subject["policy"]["axes"], ~w(axis_w axis_x axis_y axis_y)),
      put_in(subject["policy"]["kind"], "weighted"),
      %{subject | "tie_breaks" => ["q1"]},
      %{subject | "scored" => ["q1", "q1"]},
      %{subject | "scored" => ["q1" | :improper]},
      %{subject | "en" => %{}},
      Map.put(subject, "arbitrary", true)
    ]

    for bad <- malformed do
      register(bad, owner)
      assert @invalid == CandidatePackage.validate_application(bad, owner)
    end
  end

  test "the existing role-bound owners require all five external approvals without opening participant routes" do
    fixture(fn f ->
      {subject, _method} = external_fixture()
      owner = f.author.id

      assert @denied == Temperament.create_candidate(f.writer, subject, uuid())
      register(subject, uuid())
      assert @denied == Temperament.create_candidate(f.writer, subject, uuid())
      register(subject, owner)

      assert @denied == Temperament.create_candidate(f.methodology, subject, uuid())
      binding = approved(f, subject, :editorial)

      assert @denied == Temperament.publish_candidate(f.methodology, binding)
      assert @denied == Temperament.publish_candidate(f.publisher, binding)
      assert [] == stages(binding)

      assert {:ok, _} =
               AssessmentReview.approve(
                 f.editorial,
                 :editorial,
                 binding.reviews["editorial"],
                 binding.digest
               )

      assert @denied ==
               Temperament.publish_candidate(
                 f.publisher,
                 put_in(binding.reviews["af"], binding.reviews["en"])
               )

      assert {:ok, ^binding} = Temperament.publish_candidate(f.publisher, binding)
      assert [:published] == stages(binding)
      assert {:ok, ^binding} = Temperament.publish_candidate(f.publisher, binding)

      for locale <- ["en", "af"] do
        assert @denied == Temperament.eligible_version(owner, locale)
        assert @denied == PresentedQuestions.render(subject, binding, locale)
      end

      # Withdrawal/retirement must not require the source to remain available:
      # they only reduce eligibility and retain existing owner evidence.
      Application.delete_env(:new_you, @registry)
      assert @denied == Temperament.publish_candidate(f.publisher, binding)
      assert {:ok, :retired} = Temperament.retire_candidate(f.publisher, binding)
      assert {:ok, :withdrawn} = Temperament.withdraw_candidate(f.publisher, binding)
      assert [:published, :retired, :withdrawn] == stages(binding)
      assert @denied == Temperament.publish_candidate(f.publisher, binding)
    end)
  end

  test "revoked registration blocks review and approval without retaining a new decision" do
    fixture(fn f ->
      {subject, _method} = external_fixture()
      owner = f.author.id
      register(subject, owner)

      assert {:ok, binding} = Temperament.create_candidate(f.writer, subject, uuid())
      request = uuid()
      Application.delete_env(:new_you, @registry)
      assert @denied == Temperament.review_candidate(f.methodology, binding.id, subject, request)
      assert {:ok, nil} = Ash.get(CandidateReview, request, authorize?: false, error?: false)
      register(subject, owner)
      assert {:ok, _} = Temperament.review_candidate(f.methodology, binding.id, subject, request)
      Application.delete_env(:new_you, @registry)
      assert @denied == Temperament.approve_candidate(f.methodology, request, binding.digest)
      register(subject, owner)
      assert {:ok, _} = Temperament.approve_candidate(f.methodology, request, binding.digest)

      # Persisted external candidate remains immutable, just like neutral ones.
      assert {:ok, row} = Ash.get(Candidate, binding.id, authorize?: false)
      assert row.digest == hash(subject)
      assert row.version == subject["version"]
    end)
  end

  test "a mixed source stream never leaks external metadata through a historical neutral operator selection" do
    fixture(fn f ->
      assert {:ok, neutral} = Temperament.create_candidate(f.writer, package(), uuid())
      operator = Map.put(f.writer, :scope, :author)

      assert {:ok, %{versions: [^neutral]}} =
               Temperament.Operator.read(operator, neutral, "en", :status)

      {subject, _} = external_fixture()
      external = %{subject | "version" => 2}
      register(external, f.author.id)
      assert {:ok, _} = Temperament.create_candidate(f.writer, external, uuid())

      assert @denied == Temperament.Operator.read(operator, neutral, "en", :status)
      assert @denied == Temperament.Operator.read(operator, :open, "en", :open)
    end)
  end

  defp fixture(fun),
    do: P805.with_credential_fixture(fn -> fun.(with_publisher(parties())) end)

  defp register(subject, author_id) do
    receipt = subject["receipt"]

    registration = %{
      author_id: author_id,
      ticket: "WELL-607",
      version: subject["version"],
      candidate_digest: hash(subject),
      packet_digest: receipt["packet_digest"],
      method_id: receipt["method_id"],
      method_version: receipt["method_version"],
      method_digest: receipt["method_digest"],
      locale_digests: receipt["locale_digests"]
    }

    Application.put_env(:new_you, @registry, %{receipt["id"] => registration})
  end

  defp external_fixture do
    semantic = Map.new(Enum.zip(~w(o1 o2 o3 o4), @axes))
    locales = %{"en" => String.duplicate("a", 64), "af" => String.duplicate("b", 64)}

    method = %{
      id: "fictional_package",
      version: 1,
      policy: :equal_unit,
      axes: @axes,
      locale_digests: locales,
      questions: %{"q1" => semantic}
    }

    question = %{
      "weight" => 1,
      "options" =>
        Map.new(semantic, fn {id, axis} ->
          {id, %{"weight" => 1, "meaning" => id, "contributions" => %{axis => 1}}}
        end)
    }

    localized = fn label ->
      %{
        "q1" => %{
          "text" => label,
          "options" =>
            Map.new(semantic, fn {id, _axis} ->
              {id, %{"text" => label <> " " <> id, "meaning" => id}}
            end)
        }
      }
    end

    subject = %{
      "source" => "external-test-v1",
      "requirements" => ~w(methodology content en af editorial),
      "version" => 1,
      "policy" => %{"kind" => "equal-unit-v1", "axes" => @axes},
      "scored" => ["q1"],
      "questions" => %{"q1" => question},
      "en" => localized.("Fictional external prompt EN"),
      "af" => localized.("Fictional external prompt AF"),
      "tie_breaks" => [],
      "distance_thresholds" => [],
      "receipt" => %{
        "id" => "fictional_source_receipt",
        "ticket" => "WELL-607",
        "packet_digest" => String.duplicate("c", 64),
        "method_id" => method.id,
        "method_version" => method.version,
        "method_digest" => hash(method),
        "locale_digests" => locales
      }
    }

    {subject, method}
  end

  defp stages(binding) do
    results =
      for resource <- [
            NewYou.Audit.AssessmentPublication,
            NewYou.Content.AssessmentPublication,
            Temperament.AssessmentPublication
          ] do
        resource
        |> Ash.Query.filter(candidate_id == ^binding.id)
        |> Ash.read!(authorize?: false)
        |> Enum.map(& &1.stage)
        |> Enum.sort()
      end

    [one, second, third] = results
    assert one == second
    assert one == third
    one
  end

  defp uuid, do: Ecto.UUID.generate()

  defp hash(value),
    do:
      :crypto.hash(:sha256, :erlang.term_to_binary(value, [:deterministic]))
      |> Base.encode16(case: :lower)
end
