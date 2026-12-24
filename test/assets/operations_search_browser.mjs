// Run against an isolated DEV or TEST preview with external browser tooling.
import assert from "node:assert/strict"
import {createRequire} from "node:module"
import {resolve} from "node:path"

const require = createRequire(resolve(process.env.BROWSER_TOOLS_ROOT || ".", "package.json"))
const puppeteer = require("puppeteer-core")
const base = process.env.DESIGN_SYSTEM_URL || "http://127.0.0.1:4237"
const browser = await puppeteer.launch({
  executablePath: process.env.CHROME_PATH || "/usr/bin/google-chrome",
  headless: true,
})

try {
  const page = await browser.newPage()
  const sent = []
  const network = await page.createCDPSession()
  await network.send("Network.enable")
  network.on("Network.webSocketFrameSent", event => sent.push(event.response.payloadData))
  network.on("Network.requestWillBeSent", event => sent.push(event.request.url, event.request.postData || ""))
  await page.goto(`${base}/dev/operations/plans`, {waitUntil: "networkidle0"})
  await page.waitForFunction(() => window.liveSocket?.isConnected())
  const input = "#queue-search input"
  const visibleRows = () => page.$$eval(".desk__table tbody tr:not([hidden])", rows =>
    rows.map(row => row.textContent.trim())
  )
  const focusSearch = async () => {
    await page.focus(input)
    await page.keyboard.down("Control")
    await page.keyboard.press("KeyA")
    await page.keyboard.up("Control")
  }
  await page.type(input, "Lee")
  await page.waitForFunction(() => [...document.querySelectorAll("tbody tr:not([hidden])")].length === 1)
  assert.match((await visibleRows())[0], /Lee Adams/)
  await page.click('#queue-search button[phx-value-filter="Needs attention"]')
  await page.waitForFunction(() =>
    document.querySelector('#queue-search button[phx-value-filter="Needs attention"]').getAttribute("aria-pressed") === "true"
  )
  assert.equal(await page.$eval(input, field => field.value), "Lee")
  assert.equal((await visibleRows()).length, 1)
  await page.click(".desk__table tbody tr:not([hidden]) button")
  await page.waitForSelector("dialog[open]")
  await page.keyboard.press("Escape")
  await page.waitForFunction(() => !document.querySelector("dialog"))
  await focusSearch()
  const marker = "fictional-private-search-marker"
  await page.keyboard.type(marker)
  await page.keyboard.press("Enter")
  await page.waitForFunction(() => !document.querySelector("[data-preview-no-matches]").hidden)
  assert.equal(new URL(page.url()).search, "")
  await page.click('nav a[href="/dev/operations"]')
  await page.waitForFunction(() => document.querySelector("#queue-search input")?.value === "")
  assert.ok(sent.every(payload => !payload.includes(marker)), "typed query stayed out of HTTP and LiveView traffic")
  console.log("Operations browser privacy proof PASS")
} finally {
  await browser.close()
}
