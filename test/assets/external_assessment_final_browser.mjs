import assert from "node:assert/strict"
import {createRequire} from "node:module"
import {resolve} from "node:path"

const require = createRequire(resolve(process.env.BROWSER_TOOLS_ROOT || ".", "package.json"))
const {launch} = require("puppeteer-core")
const base = process.env.ASSESSMENT_PROOF_URL
const locale = process.env.ASSESSMENT_PROOF_LOCALE
assert.ok(/^http:\/\/localhost:\d+$/.test(base) && ["en", "af"].includes(locale))
assert.ok(process.env.ASSESSMENT_PROOF_EMAIL.endsWith("@example.test"))
const home = `${base}/participant-external/${locale}`
const count = Number(process.env.ASSESSMENT_PROOF_COUNT)
const phase = process.env.ASSESSMENT_PROOF_PHASE
const family = process.env.ASSESSMENT_PROOF_AXIS_FAMILY
assert.ok([25, 37].includes(count) && ["submit", "read", "deny"].includes(phase) && ["fixture", "colour"].includes(family))
const distribution = count === 25 ? [10, 10, 4, 1] : [12, 12, 8, 5]
const selections = distribution.flatMap((n, i) => Array(n).fill(i))
const pending = "#assessment-accepted-pending"
const form = "#assessment-question"
const submit = "#assessment-final-submit button[type=submit]"
const browser = await launch({executablePath: process.env.CHROME_PATH || "/usr/bin/google-chrome", headless: true, protocolTimeout: 15000, args: ["--disable-dev-shm-usage"]})
let stage = "initialization"
const errors = []
let readPassed = false
const readStarted = performance.now()
// Only fixed stage markers, never a DOM, credential, report or raw wire value.
function readStage(next) {
  stage = next
  if (phase === "read") console.log(`W627_STAGE ${locale}: ${stage}; elapsed_ms=${Math.floor(performance.now() - readStarted)}`)
}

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
  if (phase !== "submit") {
    readStage("fresh exact committed report or denial")
    await page.evaluateOnNewDocument(() => {
      const property = Object.getOwnPropertyDescriptor(WebSocket.prototype, "onmessage")
      Object.defineProperty(WebSocket.prototype, "onmessage", {...property, set(listener) {
        if (this.url.includes("/live/websocket")) window.__externalSocket = this
        property.set.call(this, listener)
      }})
    })
    readStage("external report fresh authenticated sign-in")
    await signIn(page)
    readStage("external report exact route connected")
    await page.goto(home + "/assessment")
    await connected(page)
    if (phase === "read") {
      readStage("external first committed report authorized visibility")
      await page.waitForSelector("#assessment-committed-report", {visible:true})
      assert.equal(await page.$$eval("[data-report-section]", sections => sections.length), 12)
      const values = await page.$$eval("[data-report-section=exact_score_breakdown] dd", nodes => nodes.map(node => node.textContent.trim()).sort())
      assert.deepEqual(values, distribution.map(n => `${n} / ${count}`).sort())
      assert.equal(await page.$eval("[data-report-section=primary_temperament] p", node => node.textContent.trim()), locale === "af" ? "Jou antwoorde dui nie duidelik op een resultaat nie. Ons gaan nie raai nie." : "Your answers don’t point clearly to one result. We won’t guess.")
      await page.focus("#assessment-report-title")
      assert.equal(await page.evaluate(() => document.activeElement.id), "assessment-report-title")
      await page.setViewport({width:320,height:800})
      await page.evaluate(() => { document.documentElement.style.fontSize = "200%" })
      assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true)
      assert.equal(await page.$eval("html", html => html.lang), locale)
      readStage("external report home connected and authorized link visible")
      await page.goto(home)
      await connected(page)
      await page.waitForSelector("#assessment-open-report", {visible:true})
      await page.focus("#assessment-open-report")
      readStage("external authorized keyboard report navigation")
      await Promise.all([page.waitForNavigation(), page.keyboard.press("Enter")])
      readStage("external second committed report authorized visibility")
      await connected(page)
      await page.waitForSelector("#assessment-committed-report", {visible:true})
      const axisLabels = await page.$$eval("[data-report-section=exact_score_breakdown] dt", nodes => nodes.map(n => n.textContent.trim()).sort())
      const expectedLabels = locale === "af" ? ["TEST-groep W", "TEST-groep X", "TEST-groep Y", "TEST-groep Z"] : ["TEST group W", "TEST group X", "TEST group Y", "TEST group Z"]
      const approvedColors = locale === "af" ? ["Blou", "Geel", "Groen", "Rooi"] : ["Blue", "Green", "Red", "Yellow"]
      assert.deepEqual(axisLabels, (family === "colour" ? approvedColors : expectedLabels).sort())
      readStage("deterministic persisted-handler and late-generation controls, not a BFCache claim")
      const beforeSimulatedRestore = await page.evaluate(() => performance.timeOrigin)
      assert.equal(await page.evaluate(() => {
        window.dispatchEvent(new PageTransitionEvent("pagehide", {persisted:true}))
        const main = document.querySelector("#main-content")
        return main.hidden === true && main.inert === true
      }), true)
      readStage("simulated persisted pageshow schedules fresh navigation")
      const simulatedNavigation = page.waitForNavigation()
      // Return the DevTools evaluation before the event initiates a real reload.
      // The dispatched persisted flag is synthetic; waitForNavigation witnesses
      // an actual fresh document rather than manufacturing a browser restore.
      await page.evaluate(() => {
        setTimeout(() => window.dispatchEvent(new PageTransitionEvent("pageshow", {persisted:true})), 0)
      })
      await simulatedNavigation
      await connected(page)
      await page.waitForSelector("#assessment-committed-report", {visible:true})
      assert.notEqual(await page.evaluate(() => performance.timeOrigin), beforeSimulatedRestore)
      readStage("simulated obsolete generation callback then fresh current authorization")
      // Deterministic handler control through the pinned mounted hook. No
      // network ACK is manufactured as owner evidence; a real current server
      // reauthorization follows the obsolete callback and is required to reveal.
      assert.equal(await page.evaluate(() => {
        const root = document.querySelector("[data-phx-session].phx-connected")
        const main = document.querySelector("#main-content")
        const hook = window.liveSocket.getViewByEl(root)?.getHook(main)
        if (!hook) return false
        const original = hook.pushEvent
        let delayed
        try {
          hook.pushEvent = (_event, _payload, callback) => {delayed = callback}
          hook.reauthorize()
          hook.disconnected()
          if (typeof delayed !== "function") return false
          delayed({authorized:true})
          return main.hidden === true && main.inert === true
        } finally {
          hook.pushEvent = original
          hook.reauthorize()
        }
      }), true)
      await page.waitForSelector("#assessment-committed-report", {visible:true})

      readStage("actual current report back-forward and valid same-mounted reconnect")
      await page.goBack()
      await connected(page)
      await page.waitForSelector("#assessment-open-report", {visible:true})
      await page.goForward()
      await connected(page)
      await page.waitForSelector("#assessment-committed-report", {visible:true})
      readStage("actual current report valid disconnect hides protected view")
      await page.setOfflineMode(true)
      await page.evaluate(() => window.__externalSocket?.close(4000, "synthetic valid reconnect"))
      await page.waitForFunction(() => document.querySelector("#main-content")?.hidden === true && !document.querySelector("#assessment-external-offline")?.hidden)
      readStage("actual current report valid reconnect reauthorizes")
      await page.setOfflineMode(false)
      await connected(page)
      await page.waitForSelector("#assessment-committed-report", {visible:true})
      assert.equal(await page.$$eval("[data-report-section]", sections => sections.length), 12)

      readStage("capture actual visited home and report history entries")
      const historyClient = await page.createCDPSession()
      const visited = await historyClient.send("Page.getNavigationHistory")
      const homeEntry = visited.entries[visited.currentIndex - 1]
      const reportEntry = visited.entries[visited.currentIndex]
      const homePath = new URL(home).pathname
      const reportPath = new URL(home + "/assessment").pathname
      assert.ok(Number.isInteger(homeEntry?.id) && Number.isInteger(reportEntry?.id) && homeEntry.id !== reportEntry.id)
      assert.equal(new URL(homeEntry.url).pathname, homePath)
      assert.equal(new URL(reportEntry.url).pathname, reportPath)
      assert.equal(new URL(page.url()).pathname, reportPath)

      // Keep the same mounted document, disconnect before the independent owner
      // withdrawal, then require current reauthorization rather than exposing cached content.
      readStage("same mounted protected report disconnect and owner withdrawal")
      await page.setOfflineMode(true)
      await page.evaluate(() => window.__externalSocket?.close(4000, "synthetic current owner cut"))
      await page.waitForFunction(() => document.querySelector("#main-content")?.hidden === true && !document.querySelector("#assessment-external-offline")?.hidden)
      readStage("actual owner withdrawal handshake")
      console.log("W627_REAUTHORIZE")
      const response = await new Promise((resolve, reject) => {
        // This is a one-way, single-use marker. Pausing a Node stdin pipe
        // owned by BEAM Port leaves the child alive after natural completion.
        // Close the input after the marker (or timeout) so exit remains natural.
        const onData = input => {
          clearTimeout(timer)
          const marker = input.toString().trim()
          process.stdin.destroy()
          resolve(marker)
        }
        const timer = setTimeout(() => {
          process.stdin.off("data", onData)
          process.stdin.destroy()
          reject(new Error("owner cut timeout"))
        }, 30000)
        process.stdin.once("data", onData)
        process.stdin.resume()
      })
      assert.equal(response, "CONTINUE")
      readStage("actual withdrawn same mounted reconnect denies")
      await page.setOfflineMode(false)
      await connected(page)
      await page.waitForFunction(() => !document.querySelector("#assessment-committed-report") && document.querySelector("#main-content")?.hidden === true)
      // Traverse exactly the existing previously visited history entries, not
      // an invented route or fallback navigation. A persisted hook may initiate
      // a fresh load; wait on the actual connected target and denied DOM rather
      // than a particular navigation event that can be interrupted by reload.
      const traverseDenied = async (entry, path) => {
        await historyClient.send("Page.navigateToHistoryEntry", {entryId: entry.id})
        await page.waitForFunction(target => {
          const main = document.querySelector("#main-content")
          return location.pathname === target && !!document.querySelector("[data-phx-session].phx-connected") &&
            main?.hidden === true && main.inert === true &&
            !document.querySelector("#assessment-committed-report,#assessment-open-report,#assessment-final-submit,#assessment-question")
        }, {timeout:15000}, path)
        assert.equal(new URL(page.url()).pathname, path)
        const actual = await historyClient.send("Page.getNavigationHistory")
        assert.equal(new URL(actual.entries[actual.currentIndex].url).pathname, path)
      }
      readStage("actual denied history home entry")
      await traverseDenied(homeEntry, homePath)
      readStage("actual denied history report entry")
      await traverseDenied(reportEntry, reportPath)
      await historyClient.detach()
      readStage("actual denied history both target entries verified")
    } else {
      readStage("fresh exact committed report or denial")
      assert.equal(await page.$("#assessment-committed-report,#assessment-final-submit,#assessment-question"), null)
    }
    assert.deepEqual(errors, [])
    if (phase === "read") readStage("actual report client error checks passed")
    await ctx.close()
    if (phase === "read") {
      readStage("actual protected report browser context closed")
      readPassed = true
    } else {
      console.log(`PASS ${locale}: ${phase} external report boundary`)
    }
  } else {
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
  stage = "actual external home authorized Start visibility"
  await page.goto(home)
  await connected(page)
  await page.waitForSelector("#assessment-start", {visible:true})
  await Promise.all([page.waitForNavigation(), page.click("#assessment-start")])
  stage = "actual external authorized question visibility"
  await connected(page)
  await page.waitForSelector(form, {visible:true})
  assert.equal(await page.$("#assessment-review-final"), null)
  for (let i = 0; i < count; i++) {
    stage = "actual external authorized question visibility"
    await page.waitForSelector(`${form} input[type=radio]`, {visible:true})
    const options = await page.$$(`${form} input[type=radio]`)
    assert.equal(options.length, 4)
    await options[selections[i]].focus()
    await page.keyboard.press("Space")
    stage = "actual external acknowledged save"
    await page.waitForSelector(`${form} button[type=submit]`, {visible:true})
    await page.focus(`${form} button[type=submit]`)
    await page.keyboard.press("Enter")
    await page.waitForSelector('[data-save-status="saved"]')
    if (i + 1 < count) {
      stage = "actual external authorized Next visibility"
      await page.waitForSelector('button[phx-click="next"]', {visible:true})
      await page.focus('button[phx-click="next"]')
      await page.keyboard.press("Enter")
      const expected = locale === "af" ? `Vraag ${i + 2} van ${count}` : `Question ${i + 2} of ${count}`
      await page.waitForFunction(text => document.querySelector("#assessment-question-heading")?.textContent.trim() === text, {}, expected)
    }
  }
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
  assert.equal(await page.$$eval('section[aria-labelledby=assessment-review-heading] dl dt', rows => rows.length), count)
  assert.equal(await page.$$eval('section[aria-labelledby=assessment-review-heading] dl dd', rows => rows.length), count)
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
  }
} catch (error) {
  const message = String(error?.message || "")
  const reason = message.includes("not clickable") ? "not-clickable" :
    message.includes("No element found") ? "missing-element" :
    message.includes("context was destroyed") ? "context-lost" :
    message.includes("Waiting for selector") ? "selector-timeout" :
    message.includes("Navigation timeout") ? "navigation-timeout" : "other"
  console.error(`FAIL ${locale} at ${stage}: ${error.constructor.name}, client errors=${errors.length}, reason=${reason}`)
  process.exitCode = 1
} finally {
  await browser.close()
  if (readPassed) {
    readStage("actual stock Chrome closed after protected report proof")
    console.log(`PASS ${locale}: read external report boundary`)
  }
}
