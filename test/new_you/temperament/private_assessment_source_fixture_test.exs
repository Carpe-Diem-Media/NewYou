defmodule NewYou.Temperament.PrivateAssessmentSourceFixtureTest do
  use ExUnit.Case, async: false

  alias NewYou.PrivateAssessmentSourceFixture
  alias NewYou.Temperament.CandidatePackage

  @invalid {:error, :invalid_private_source}

  @tag :tmp_dir
  test "fixed private input, exact source and method digests bind a scoped receipt only", %{
    tmp_dir: root
  } do
    {expected, method} = synthetic_source(root)

    assert {:ok, prepared} = PrivateAssessmentSourceFixture.prepare(root, expected)
    owner = Ecto.UUID.generate()

    assert :verified ==
             PrivateAssessmentSourceFixture.with_registration(prepared, owner, fn subject ->
               assert {:ok, %{method: ^method}} = CandidatePackage.scoring_method(subject, owner)

               assert {:error, :invalid_candidate} =
                        CandidatePackage.validate_application(subject, Ecto.UUID.generate())

               :verified
             end)

    assert {:ok, _} = PrivateAssessmentSourceFixture.prepare(root, expected)
    refute inspect(prepared) =~ "fictional"

    assert @invalid ==
             PrivateAssessmentSourceFixture.prepare(root, %{
               expected
               | method_digest: String.duplicate("f", 64)
             })

    assert @invalid ==
             PrivateAssessmentSourceFixture.prepare(root, %{
               expected
               | packet_digest: String.duplicate("f", 64)
             })

    File.chmod!(Path.join(root, "source-af.docx"), 0o644)
    assert @invalid == PrivateAssessmentSourceFixture.prepare(root, expected)
    File.chmod!(Path.join(root, "source-af.docx"), 0o600)
    File.write!(Path.join(root, "source-af.docx"), "changed fixture")
    assert @invalid == PrivateAssessmentSourceFixture.prepare(root, expected)
  end

  @tag :tmp_dir
  test "symlink and oversized source are not read as trusted fixed input", %{tmp_dir: root} do
    {expected, _method} = synthetic_source(root)
    source = Path.join(root, "source-en.docx")
    target = Path.join(root, "other-file")
    File.rename!(source, target)
    File.ln_s!(target, source)
    assert @invalid == PrivateAssessmentSourceFixture.prepare(root, expected)
    File.rm!(source)
    write_private(source, String.duplicate("x", 1_048_577))
    assert @invalid == PrivateAssessmentSourceFixture.prepare(root, expected)
  end

  defp synthetic_source(root) do
    File.chmod!(root, 0o700)
    en = "Fictional local EN document fixture"
    af = "Fictional local AF document fixture"
    locales = %{"en" => hash_bytes(en), "af" => hash_bytes(af)}
    axes = ~w(aa bb cc dd)
    options = Map.new(Enum.zip(~w(o1 o2 o3 o4), axes))

    method = %{
      id: "fictional_source",
      version: 1,
      policy: :equal_unit,
      axes: axes,
      locale_digests: locales,
      questions: %{"q1" => options}
    }

    packet_method = method |> Map.put(:policy, "equal_unit")

    locale = fn suffix ->
      %{
        "q1" => %{
          "label" => "Fictional " <> suffix,
          "options" =>
            Map.new(options, fn {id, axis} -> {id, %{"label" => id <> suffix, "axis" => axis}} end)
        }
      }
    end

    packet =
      Jason.encode!(%{
        "method" => packet_method,
        "questions_by_locale" => %{"en" => locale.("en"), "af" => locale.("af")},
        "source_documents" => %{
          "en" => %{"sha256" => locales["en"]},
          "af" => %{"sha256" => locales["af"]}
        }
      })

    write_private(Path.join(root, "source-en.docx"), en)
    write_private(Path.join(root, "source-af.docx"), af)
    write_private(Path.join(root, "private-source-packet.json"), packet)

    {%{
       packet_digest: hash_bytes(packet),
       method_digest: hash_bytes(:erlang.term_to_binary(method, [:deterministic])),
       locale_digests: locales
     }, method}
  end

  defp write_private(path, bytes) do
    File.write!(path, bytes)
    File.chmod!(path, 0o600)
  end

  defp hash_bytes(value), do: :crypto.hash(:sha256, value) |> Base.encode16(case: :lower)
end
