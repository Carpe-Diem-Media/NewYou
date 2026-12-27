import assert from "node:assert/strict"
import {readFileSync} from "node:fs"
import test from "node:test"

const source = path => readFileSync(new URL(`../../${path}`, import.meta.url), "utf8")

test("fixture search sends no typed values to the server", async () => {
  const {DashboardPreviewSearch} = await import(
    `data:text/javascript;base64,${Buffer.from(source("assets/js/dashboard.js")).toString("base64")}`
  )
  assert.match(source("lib/new_you_web/live/operations_live.ex"), /<\.search[\s\S]*?local_preview/)
  assert.doesNotMatch(source("lib/new_you_web/live/operations_live.ex"), /handle_event\("search"/)

  const input = {value: "", matches: selector => selector === "[data-preview-search]"}
  const listeners = new Map()
  const first = {cells: [{textContent: "Avocado"}, {textContent: "14.66"}], hidden: false}
  const second = {cells: [{textContent: "Chicken"}, {textContent: "31"}], hidden: false}
  const region = {hidden: false}
  const empty = {hidden: true}
  let rows = [first, second]
  const pushEvent = () => assert.fail("local search must not emit an event")
  const el = {
    addEventListener: (event, listener) => listeners.set(event, listener),
    removeEventListener: (event, listener) => assert.equal(listeners.get(event), listener),
    querySelector: selector => ({
      "[data-preview-search]": input,
      "[data-preview-results]": region,
      "[data-preview-no-matches]": empty,
    })[selector],
    querySelectorAll: () => rows,
  }
  const hook = {...DashboardPreviewSearch, el, pushEvent}
  hook.mounted()
  const type = value => {
    input.value = value
    listeners.get("input")({target: input})
  }

  type("  AVOCADO  ")
  assert.equal(first.hidden, false)
  assert.equal(second.hidden, true)
  assert.equal(region.hidden, false)

  // A LiveView attention-filter patch replaces the currently available fixtures.
  rows = [second]
  input.value = ""
  hook.updated()
  assert.equal(input.value, "  AVOCADO  ")
  assert.equal(region.hidden, true)
  assert.equal(empty.hidden, false)

  type("fictional-private-search-marker")
  assert.equal(region.hidden, true)

  type("")
  assert.equal(second.hidden, false)
  assert.equal(region.hidden, false)
  assert.equal(empty.hidden, true)

  hook.destroyed()
})
