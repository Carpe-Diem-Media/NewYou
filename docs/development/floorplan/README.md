# NewYou code map

Floorplan groups NewYou's source by request handling, business domain, data storage and verification. The walkthrough traces bounded development registration into Identity and Communications.

## Bootstrap a worktree

Use Node.js and a separate checkout of the pinned [Floorplan source](https://github.com/haydenschmitty/floorplan/tree/94f81b463b7617e06d873ac71323ce71644c8399). For a first installation, run these commands from a parent directory outside NewYou.

```sh
git clone https://github.com/haydenschmitty/floorplan.git floorplan-upstream
git -C floorplan-upstream checkout --detach 94f81b463b7617e06d873ac71323ce71644c8399
export FLOORPLAN_SKILL_DIR="$(cd floorplan-upstream/skills/floorplan && pwd)"
```

From the NewYou worktree root, verify the pin, then copy the shared inputs and build the map. These copies replace the corresponding local inputs. Preserve and reconcile any local edits before copying.

```sh
git -C "$FLOORPLAN_SKILL_DIR" rev-parse HEAD
node --version
mkdir -p floorplan/descriptions
cp docs/development/floorplan/architecture.json floorplan/
cp docs/development/floorplan/descriptions/*.json floorplan/descriptions/
node "$FLOORPLAN_SKILL_DIR/scripts/scan.mjs" .
node "$FLOORPLAN_SKILL_DIR/scripts/build.mjs" .
```

Open `floorplan/index.html` in a browser or query the generated graph from the worktree root.

```sh
node floorplan/query.mjs overview
node floorplan/query.mjs find "payment"
node floorplan/query.mjs show lib/new_you/commerce.ex
node floorplan/query.mjs path lib/new_you_web/router.ex lib/new_you/identity.ex
```

## Refresh the local map

After meaningful source changes, refresh the active worktree's map when it helps the task.

```sh
node "$FLOORPLAN_SKILL_DIR/scripts/refresh.mjs" .
```

Refresh uses the previous scan to reconcile moved, deleted and changed files. Run a complete scan and build for a fresh worktree, missing cache, or after adopting a different scanner version. Rebuild after editing architecture or descriptions.

## Maintain shared inputs

This directory holds the shared, reviewed inputs. The root `floorplan/` directory holds ignored working copies and generated artifacts. Local refreshes leave the tracked inputs unchanged.

Compare the local input files with the current integrated versions and review the diff. Within the authorized PR scope, selectively reconcile source-verified improvements to descriptions, relationships or flows. Preserve unrelated local edits and changes already integrated by other agents. Copy only reviewed input changes. Keep the generated graph, HTML, query script, cache and scanner findings local.

Floorplan maintenance is best-effort. Canonical [implementation knowledge maps](../knowledge/) remain the source-linked records for capability semantics.

## Interpret coverage

The scanner found Elixir files but missed Phoenix routes. The architecture input adds route-to-handler links from source and selected static module references for navigation. Verify references against current source before relying on them as executable calls, authoritative mutations or dependencies.

The design-system routes compile only in DEV/TEST. Browser registration and verification resend require the controller's bounded development entry checks. Route links record source declarations. Verify actual runtime reachability, authorization, feature completion and production release readiness separately. See the [registration capability map](../knowledge/identity.registration.json) for its scope and lifecycle.
