if Mix.env() == :test do
  defmodule NewYouWeb.DeclaredProfileCopy do
    @moduledoc false

    @directory Path.expand("../../docs/delivery/content-evidence/copy/evidence", __DIR__)
    @packet Path.join(@directory, "FP003_DECLARED_PROFILE_BROWSER_COPY_APPROVED_v0.1.1.json")
    @external_resource @packet
    @bytes File.read!(@packet)
    @digest "f1f04197fe87da265875c3f95758127e4aa3413bddadaec537f2ffa661bf0762"

    if Base.encode16(:crypto.hash(:sha256, @bytes), case: :lower) != @digest do
      raise "Declaration copy approval digest mismatch"
    end

    @approval Jason.decode!(@bytes)
    for {name, digest} <- @approval["source_candidate"]["files_sha256"] do
      path = Path.join([@directory, "sources", name])
      @external_resource path
      if Base.encode16(:crypto.hash(:sha256, File.read!(path)), case: :lower) != digest do
        raise "Declaration copy source mismatch"
      end
    end

    @variants (for locale <- ~w(en af), into: %{} do
                 strings =
                   Map.new(@approval["copy_items"], fn row ->
                     {String.replace_prefix(row["key"], "temperament.declaration.", ""),
                      row[locale]["text"]}
                   end)

                 {locale, strings}
               end)

    def fetch(locale) do
      # The TEST proof can withhold an approved locale, never supply wording.
      if Process.get({__MODULE__, :unavailable}) == locale,
        do: :error,
        else: Map.fetch(@variants, locale)
    end

    def version, do: @digest
  end
end
