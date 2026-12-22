# FP-003 WELL-345 inert test preparation

Experimental, **do not merge**. This fixture does not implement WELL-345
or demonstrate AC-050, AC-052, AC-067 or AC-082.
Base is the independently verified original T02 integration, caf598bb.
The source for terms and copy is the delivery ZIP T03/CONTEXT/PROOF and the
exact scoped v0.2 owner-approved text on WELL-345, not this fixture's labels.

The suite is discoverable by standard Mix test inventory and shards. For a
focused run using the usual isolated TEST profile from the repository root:

    mise exec -- devcore-project run test -- mix test test/fp003_lab/well345_save_status_preparation_test.exs

To run only these in-memory cases without booting the application or starting
a database, use the pinned toolchain directly:

    mise exec -- elixir -e 'ExUnit.start()' -r test/fp003_lab/well345_save_status_preparation_test.exs

The cases themselves never call Phoenix, a database, an owner or provider.
They do not add routes, render participant copy, or authorize access. They
use only fictional revision labels and observation records and do not edit
official owner APIs, canonical maps, configuration, or real records.

The mock oracle exercises a planned distinction: confirmed save versus pending,
lost acknowledgement, definite rejection, independently observed newer version,
or externally indistinguishable unavailability. Holding the edit constant, the
tests compare the same, next and skipped revisions for two fictional observation
kinds. Reading a fabricated receipt twice and checking its fixed hold label is
not retrying a write: it proves neither persistence, one held credit nor
idempotency. The fresh authorized-read sentinel and the match token are test
labels, not fields to expose or accept.
Never output a confirmed recovery hold from the current owner's generic result.

After independent Ready, replace each mock receipt with the canonical owner
read at the actual TEST-only route seam. Establish a fresh authorized session
on participant Home without a previously stored attempt ID; verify right X,
one held cycle, pinned version and locale, no answer-bearing diagnostics, real
stale/reconnect behavior, and the negative production route. Add browser focus,
persistent labels and announcements, authority and durable-cut proof where
applicable. Retain no final-submit or scoring route. Compare the approved
copy exactly and use existing owner interfaces, not this test oracle as code.
