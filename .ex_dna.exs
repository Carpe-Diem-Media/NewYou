# ExDNA configuration for standalone `mix ex_dna` runs.
#
# Development-only static analysis: ExDNA is a dev/test dependency with
# `runtime: false` and never participates in production execution.
#
# These settings are deliberately conservative: literals are kept and
# near-miss matching is off, so only exact and renamed-variable clones match.
# The `exdna-audit` profile in `.credo.exs` passes the same values to the
# ExDNA.Credo check, because the Credo check does not read this file.
# Keep both in agreement when changing either.
%{
  # Application source only; tests and generated code are out of scope.
  paths: ["lib/"],
  # Minimum AST node count for a fragment to be considered a clone.
  min_mass: 40,
  # A clone needs at least two occurrences.
  min_occurrences: 2,
  # 1.0 disables near-miss (Type-III) matching.
  min_similarity: 1.0,
  # :keep compares literal values; :abstract would also match differing literals.
  literal_mode: :keep,
  # Treat `x |> f()` and `f(x)` as the same shape.
  normalize_pipes: true,
  # No macro bodies are skipped, so Ash DSL blocks stay visible to the analysis.
  excluded_macros: [],
  # No suppressed paths.
  ignore: []
}
