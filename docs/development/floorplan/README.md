# NewYou code map

Floorplan groups NewYou's source by request handling, business domain, data storage and verification. The registration walkthrough traces the request into Identity and Communications.

## Build the map locally

Use Node.js and a checkout of [Floorplan](https://github.com/haydenschmitty/floorplan) at commit `94f81b463b7617e06d873ac71323ce71644c8399`. Set `FLOORPLAN_SKILL_DIR` to the absolute path of that checkout's `skills/floorplan` directory. From the NewYou root, run the following in a fresh worktree or after preserving any local map edits. These copies replace the corresponding local map inputs.

```sh
mkdir -p floorplan/descriptions
cp docs/development/floorplan/architecture.json floorplan/
cp docs/development/floorplan/descriptions/*.json floorplan/descriptions/
node "$FLOORPLAN_SKILL_DIR/scripts/scan.mjs" .
node "$FLOORPLAN_SKILL_DIR/scripts/build.mjs" .
```

Open `floorplan/index.html` in a browser. Floorplan keeps its generated graph, viewer and scanner cache in the ignored `floorplan/` directory.

## Coverage

The upstream scanner finds Elixir files but did not detect Phoenix routes in the initial scan. The architecture JSON adds route-to-handler links and selected static module references from source. Review those links against the router and referenced modules when refreshing the map. The map provides an architectural overview. Dynamic dispatch, endpoint authorization and runtime behavior require separate verification.
