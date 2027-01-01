# Food search benchmark

12 December 2026 · [Architecture proposal](food-data-architecture.md) · Postgrex benchmark (`food-search-bench.exs`) · Offline projection helper (`food-export-profile.py`)

This experiment measures local PostgreSQL discovery queries over a four-column projection from the downloaded Open Food Facts export. It includes the full stream, without a country or product subset. It measures neither end-to-end Phoenix latency nor Ash authorisation, production import throughput, clinical fitness or sustained concurrency.

## Reproduction

Run from the NewYou worktree after checking DevCore. Observed local HEAD 21a2c97ad76fb213a10a7adc05a492b7666411b7. The repository pins matched main for the relevant application packages. The diagnostic used PostgreSQL 18.6, Postgrex 0.23.0, Elixir 1.20.5 and OTP 29.1.2. No project dependencies were added.

The downloaded gzip is 12,987,274,107 bytes, SHA-256 505da0c9a0b16e876648a2a21e25cfc0839ac645fbd1fd7e67d19a30471e772e. The offline helper uses pigz and an isolated orjson 3.13.0 environment to stream JSONL into CSV. It collapses whitespace, removes NULs and takes up to 300 characters per field. Country means the en:south-africa tag, not proven availability. This helper is for the measurement only.

```sh
devcore-project doctor
mise current
mise exec -- elixir --version
# In a private scratch directory with the helper and an isolated environment
set -o pipefail
pigz -dc ~/Downloads/openfoodfacts-products.jsonl.gz | .venv/bin/python profile_off.py > products.csv
# From the worktree, using the existing compiled TEST dependencies
mise exec -- devcore-project run test -- elixir -pa '_build/test/lib/*/ebin' ~/Documents/NewYou/food-search-bench.exs /tmp/ny-off-bench/products.csv
```

The local scratch helper profile_off.py is preserved as food-export-profile.py. DevCore doctor passed. The benchmark asserts the TEST identity and allocation before creating its session-local table. COPY, indexes, ANALYZE and reads affect that table only. PostgreSQL removes the table and indexes on commit. No extensions, application records, migrations or persistent database objects are required.

The first unindexed readings are individual timings. For each indexed query, warm up once and then time 30 calls through Postgrex on the same connection, limited to 20 results. Median averages the two middle calls and p95 is the 29th sorted observation. The text queries order by code. The code lookup is exact and keeps leading zeros. See the [captured plans](food-search-plans.txt) for buffer and query details. Results from a single machine are descriptive.


## Export coverage

The full scan completed in 391.9 seconds with a successful gzip pipeline exit. All 4,755,629 JSON lines decoded as objects. The TEST table had the same row count. There were 4,755,628 nonempty barcode fields, 4,411,400 nonempty product names and 3,033,506 nonempty brand fields. Field presence does not validate the contents. Of 10,235 rows tagged South Africa, 9,499 had a name and 736 did not. Keep barcode discovery available when a label is missing. Never infer that a missing product name implies a missing or zero nutrient value.

There were 4,755,567 distinct nonempty barcode strings and 61 further occurrences. This counts repeated rows beyond the first occurrence, not 61 distinct duplicated codes. A unique constraint on barcode alone would reject evidence. Preserve the source locator and release, and resolve ambiguous codes explicitly.

## Indexed query timings in milliseconds

| Predicate | Median | p95 | Plan used |
|---|---:|---:|---|
| Barcode 0075070350560 | 0.224 | 0.254 | Barcode B-tree |
| ZA chocolate | 0.488 | 0.525 | ZA partial GIN |
| ZA choc prefix | 0.694 | 0.774 | ZA partial GIN |
| Global milk | 14.250 | 14.472 | Ordered B-tree with text filter |
| Global peanut butter | 30.461 | 32.752 | Global GIN |
| Global chick and breas prefixes | 37.007 | 38.145 | Global GIN |

Single pre-index calls took 228 ms for barcode, 262 ms for ZA chocolate and 9,888 ms for global peanut butter. These are not matched repeated cold/warm comparisons. The barcode returned one record. Each other query returned the first 20. PostgreSQL fetched 16,605 index candidates for peanut butter and 14,973 for the two global prefixes before sorting. A small result limit alone does not bound database work.

The projected heap occupied 360,448,000 bytes. Index builds took 6.333 s for barcode (150,650,880 bytes), 0.309 s for the ZA partial index (589,824 bytes), and 19.649 s for global text (101,990,400 bytes). These main-fork sizes exclude source payloads, revisions, other relations, WAL, replicas and application overhead.

**Decision.** Keep exact barcode lookup global and non-unique. Default branded text discovery to a visible ZA scope, backed by the partial index. Make global search explicit. Reserve the full GIN index for deployments offering that path. Require an intentional match before catalogue admission. Run the same workload against the authorised Ash read actions with stable ranking and concurrency before deciding service targets.
