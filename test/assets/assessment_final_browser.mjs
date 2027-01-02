import assert from "node:assert/strict"
import {createRequire} from "node:module"
import {resolve} from "node:path"

const require = createRequire(resolve(process.env.BROWSER_TOOLS_ROOT || ".", "package.json"))
const {launch} = require("puppeteer-core")
const base = process.env.ASSESSMENT_PROOF_URL
const locale = process.env.ASSESSMENT_PROOF_LOCALE
assert.ok(/^http:\/\/localhost:\d+$/.test(base) && ["en", "af"].includes(locale))
assert.ok(process.env.ASSESSMENT_PROOF_EMAIL.endsWith("@example.test"))
const home = `${base}/participant/${locale}`
const pending = "#assessment-accepted-pending"
const form = "#assessment-question"
const submit = "#assessment-final-submit button[type=submit]"
const browser = await launch({executablePath: process.env.CHROME_PATH || "/usr/bin/google-chrome", headless: true, args: ["--disable-dev-shm-usage"]})
let stage = "initialization"
const errors = []

async function signIn(page) {
  page.on("console", message => {
    if (/(?:^|[^a-z0-9_-])[qo][12](?:$|[^a-z0-9_-])/i.test(message.text())) errors.push("assessment identifier")
  })
  page.on("request", request => {
    if (/(?:^|[^a-z0-9_-])[qo][12](?:$|[^a-z0-9_-])/i.test(decodeURIComponent(request.url()))) errors.push("assessment identifier")
  })
  page.on("pageerror", () => errors.push("page error"))
  await page.goto(`${base}/login?locale=${locale}`)
  await page.type("#email", process.env.ASSESSMENT_PROOF_EMAIL)
  await page.type("#password", process.env.ASSESSMENT_PROOF_PASSWORD)
  await Promise.all([page.waitForNavigation(), page.click("#password-login button[type=submit]")])
  assert.equal(new URL(page.url()).pathname, "/session/protected")
}

async function connected(page) { await page.waitForSelector("[data-phx-session].phx-connected") }

try {
  const ctx = await browser.createBrowserContext()
  const page = await ctx.newPage()
  page.setDefaultTimeout(10_000)
  await page.evaluateOnNewDocument(() => {
    const property = Object.getOwnPropertyDescriptor(WebSocket.prototype, "onmessage")
    Object.defineProperty(WebSocket.prototype, "onmessage", {...property, set(listener) {
      property.set.call(this, function(event) {
        if (window.__dropFinal && typeof event.data === "string" && event.data.includes("assessment-accepted-pending")) {
          window.__dropFinal = false
          document.documentElement.dataset.finalReceiptDropped = "true"
          this.close(4000, "synthetic final reply interruption")
          return
        }
        if (typeof listener === "function") return listener.call(this, event)
      })
    }})
  })
  stage = "actual signed in start and full saved answers"
  await signIn(page)
  await page.goto(home)
  await connected(page)
  await Promise.all([page.waitForNavigation(), page.click("#assessment-start")])
  await connected(page)
  assert.equal(await page.$("#assessment-review-final"), null)
  await page.focus(`${form} input[type=radio]`)
  await page.keyboard.press("Space")
  await page.focus(`${form} button[type=submit]`)
  await page.keyboard.press("Enter")
  await page.waitForSelector('[data-save-status="saved"]')
  await page.focus('button[phx-click="next"]')
  await page.keyboard.press("Enter")
  await page.waitForFunction(expected => document.querySelector("#assessment-question-heading")?.textContent.trim() === expected, {}, locale === "af" ? "Vraag 2 van 2" : "Question 2 of 2")
  await page.focus(`${form} input[type=radio]`)
  await page.keyboard.press("Space")
  await page.focus(`${form} button[type=submit]`)
  await page.keyboard.press("Enter")
  await page.waitForSelector("#assessment-review-final")
  stage = "valid versus invalid CSRF raw LiveView join"
  // Reuse the actual opaque server-signed mount from this isolated fixture.
  // No credentials, session token, raw wire frame or response body leaves the page.
  const joinResult = await page.evaluate(async () => {
    const root = document.querySelector("[data-phx-session].phx-connected")
    const actual = document.querySelector('meta[name="csrf-token"]')?.content
    if (!root?.id || !actual) return "missing-control"
    const topic = "lv:" + root.id
    const join = (token) => new Promise(resolve => {
      const endpoint = new URL("/live/websocket", location.href)
      endpoint.protocol = endpoint.protocol === "https:" ? "wss:" : "ws:"
      endpoint.searchParams.set("vsn", "2.0.0")
      endpoint.searchParams.set("_csrf_token", token)
      const socket = new WebSocket(endpoint)
      let completed = false
      const finish = result => {
        if (completed) return
        completed = true
        clearTimeout(timer)
        socket.close()
        resolve(result)
      }
      const timer = setTimeout(() => finish("timeout"), 5000)
      socket.onopen = () => socket.send(JSON.stringify(["1", "1", topic, "phx_join", {
        url: location.href,
        params: {_csrf_token:token, _mounts:0, _mount_attempts:0},
        session: root.getAttribute("data-phx-session"),
        static: root.getAttribute("data-phx-static") || null,
        sticky: root.hasAttribute("data-phx-sticky")
      }]))
      socket.onmessage = event => {
        if (typeof event.data !== "string") return
        const frame = JSON.parse(event.data)
        if (frame[1] === "1" && frame[2] === topic && frame[3] === "phx_reply") {
          finish(frame[4]?.status === "ok" ? "ok" : frame[4]?.status === "error" && frame[4]?.response?.reason === "stale" ? "stale" : "other-reply")
        }
      }
      socket.onerror = () => finish("transport-error")
      socket.onclose = () => finish("transport-closed")
    })
    const valid = await join(actual)
    const invalid = await join("invalid-csrf")
    return `${valid}/${invalid}`
  })
  assert.equal(joinResult, "ok/stale")
  stage = "deliberate review and reflow"
  await page.focus("#assessment-review-final")
  await page.keyboard.press("Enter")
  await page.waitForSelector(submit, {visible:true})
  assert.equal(await page.$$eval('section[aria-labelledby=assessment-review-heading] dl dt', rows => rows.length), 2)
  assert.equal(await page.$$eval('section[aria-labelledby=assessment-review-heading] dl dd', rows => rows.length), 2)
  assert.equal(await page.$(pending), null)
  await page.setViewport({width:320,height:800})
  await page.evaluate(() => { document.documentElement.style.fontSize = "200%" })
  assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true)
  stage = "committed submit with dropped acknowledgement"
  await page.evaluate(() => { window.__dropFinal = true })
  await page.focus(submit)
  await page.keyboard.press("Enter")
  await page.waitForFunction(() => document.documentElement.dataset.finalReceiptDropped === "true")
  await page.reload()
  await connected(page)
  await page.waitForSelector(pending, {visible:true})
  assert.equal(await page.$(form), null)
  assert.equal(await page.$("#assessment-final-submit"), null)
  stage = "new sign-in finds actual pending without repeat"
  const fresh = await browser.createBrowserContext()
  const returnPage = await fresh.newPage()
  await signIn(returnPage)
  await returnPage.goto(home)
  await connected(returnPage)
  await returnPage.waitForSelector(pending, {visible:true})
  assert.equal(await returnPage.$("#assessment-start,#assessment-continue,#assessment-final-submit,[data-report-next-step]"), null)
  assert.equal(await returnPage.$eval("html", html => html.lang), locale)
  assert.deepEqual(errors, [])
  await fresh.close()
  await ctx.close()
  console.log(`PASS ${locale}: final browser lost acknowledgement and exact owner recovery`)
} catch (error) {
  console.error(`FAIL ${locale} at ${stage}: ${error.constructor.name}, client errors=${errors.length}`)
  process.exitCode = 1
} finally {
  await browser.close()
}
