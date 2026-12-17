# FP-003 VS-04-T01 / WELL-362 fictional vector handoff proof

**Experimental only. Do not merge. No FP-003 milestone or acceptance criterion is complete.**

This standalone, offline proof checks that a caller can pass a pinned version and
complete fictional selections to a fixture lookup, get the identical precomputed
opaque vector for the same semantic IDs in English and Afrikaans, and get one
generic error when no accepted fixture entry matches. It does not calculate or
interpret the vector. The two-question fixture, labels, slots, and size bounds
are arbitrary proof inputs, not NewYou rules for scoring, normalization, or
eligibility.

From the experimental worktree, run:

```sh
mise exec -- elixir -e 'ExUnit.start(); Code.require_file(hd(System.argv()))' -- test/labs/fp003_vs04_t01/scoring_boundary_test.exs
```

Mix discovers `scoring_boundary_test.exs` in its normal test suite. Both the
lookup helper and ExUnit test modules are in that file, outside NewYou's runtime. The
standalone command above does not connect to a database, load app configuration
or credentials, start NewYou, or access the network.
The `:fictional_fixture` marker is a test label, not a signature, consent check,
publication approval or security control. Input maps are already decoded. The
proof cannot establish safe parsing, duplicate keys at the wire boundary, or
equivalent reviewed real-language content.

## Carry-forward checklist

- Use this only as a sketch, not as a scoring implementation or drop-in code.
- Independently clear and integrate VS-03-T03 and record the applicable VS-01-T02,
  VS-02, E02 and P01 receipts before Ready. Separately verify applicable IP and
  methodology authority, version-pinned reference vectors and AF/EN content.
- For the native ticket, turn the frozen ZIP's AC-076 and first-introduction
  assertions into red-first tests using separately authorized exact inputs.
  Method validity, overflow, scoring, normalization, ties, masks, clinical
  content, and identity/rights/private-data rules are deliberately unimplemented.
- Keep any actual final accept, result persistence, paid report, original-credit
  consumption, annual history, and participant surface in their separate native
  slices. No release capability or merge approval is implied.
