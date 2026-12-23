import assert from "node:assert/strict"
import {spawn} from "node:child_process"
import {once} from "node:events"
import {createInterface} from "node:readline"
import {setTimeout as delay} from "node:timers/promises"
import {createRequire} from "node:module"
import {resolve} from "node:path"

const require = createRequire(resolve(process.env.BROWSER_TOOLS_ROOT || ".", "package.json"))
const {launch} = require("puppeteer-core")
const base = process.env.ASSESSMENT_PROOF_URL
const recoveryBase = process.env.ASSESSMENT_PROOF_RECOVERY_URL
const locale = process.env.ASSESSMENT_PROOF_LOCALE
assert.ok(/^http:\/\/localhost:\d+$/.test(base) && ["en", "af"].includes(locale))
assert.ok(/^http:\/\/localhost:\d+$/.test(recoveryBase) && recoveryBase !== base)
assert.ok(process.env.ASSESSMENT_PROOF_EMAIL.endsWith("@example.test"))

const messages = locale === "af"
  ? {failed: "Ons kon nie jou veranderinge stoor nie. Probeer weer.", retry: "Probeer weer stoor",
     saved: "Jou vordering is gestoor.", q1: "Vraag 1 van 2", q2: "Vraag 2 van 2",
     uncertain: "Ons kon nie bevestig of jou veranderinge gestoor is nie. Gaan jou internetkonneksie na. Sodra jy weer aanlyn is, kyk of jou jongste antwoorde gestoor is."}
  : {failed: "We couldn’t save your changes. Try again.", retry: "Try saving again",
     saved: "Your progress is saved.", q1: "Question 1 of 2", q2: "Question 2 of 2",
     uncertain: "We couldn’t confirm whether your changes were saved. Reconnect and check your saved progress."}

const browser = await launch({
  executablePath: process.env.CHROME_PATH || "/usr/bin/google-chrome",
  headless: true,
  args: ["--disable-dev-shm-usage"]
})

let stage = "initialization"
const errors = []
const home = `${base}/participant/${locale}`
const form = "#assessment-question"
const radio = `${form} input[type=radio]`
let recovery
const control = createInterface({input: process.stdin})

async function controlRight(command) {
  const response = once(control, "line", {signal: AbortSignal.timeout(8_000)})
  console.log("MG450:" + command)
  assert.deepEqual(await response, ["OK"])
}

function observePage(page) {
  const inspect = text => {
    if (/(?:^|[^a-z0-9_-])[qo][12](?:$|[^a-z0-9_-])/i.test(text)) errors.push("assessment identifier")
  }
  page.on("console", message => inspect(message.text()))
  page.on("request", request => inspect(decodeURIComponent(request.url())))
  page.on("framenavigated", frame => inspect(decodeURIComponent(frame.url())))
  page.on("pageerror", () => errors.push("page error"))
}

async function signIn(page, endpoint) {
  observePage(page)
  await page.goto(`${endpoint}/login?locale=${locale}`)
  await page.type("#email", process.env.ASSESSMENT_PROOF_EMAIL)
  await page.type("#password", process.env.ASSESSMENT_PROOF_PASSWORD)
  await Promise.all([page.waitForNavigation(), page.click("#password-login button[type=submit]")])
  assert.ok(new URL(page.url()).pathname === "/session/protected")
}

async function visibleDeadline(page) {
  const time = await page.waitForSelector("#assessment-deadline", {visible:true})
  const [iso, text] = await time.evaluate(node => [node.dateTime, node.innerText.trim()])
  const date = new Date(iso)
  const months = locale === "af" ? "Jan Feb Mrt Apr Mei Jun Jul Aug Sep Okt Nov Des" :
    "Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec"
  const stamp = `${iso.slice(8, 10)} ${months.split(" ")[date.getUTCMonth()]} ${iso.slice(0, 4)}, ${iso.slice(11, 16)} UTC`
  assert.equal(text, locale === "af" ? `Jou onvoltooide assessering verval op ${stamp}.` :
    `Your unfinished assessment expires at ${stamp}.`)
  return iso
}

async function navigateWithKeyboard(page, direction, expected) {
  await page.focus(`button[phx-click="${direction}"]`)
  await page.keyboard.press("Enter")
  await page.waitForFunction(text =>
    document.activeElement.id === "assessment-question-heading" &&
      document.activeElement.textContent.trim() === text, {}, expected)
}

async function bootRecovery() {
  recovery = spawn("mise", [
    "exec", "--", "mix", "run", "--no-start", "--no-compile", "-e",
    "NewYou.Temperament.AssessmentBrowserProof.serve_recovery()"
  ], {detached:true, stdio:["pipe", "ignore", "ignore"]})
  for (let attempt = 0; attempt < 100; attempt++) {
    if (recovery.exitCode !== null || recovery.signalCode !== null) throw new Error("Recovery server exited")
    try {
      const response = await fetch(`${recoveryBase}/login?locale=${locale}`, {signal: AbortSignal.timeout(250)})
      if (response.ok) return
    } catch { /* wait for the independently booted application */ }
    await delay(100)
  }
  throw new Error("Recovery server did not start")
}

async function stopRecovery() {
  if (!recovery?.pid || recovery.exitCode !== null || recovery.signalCode !== null) return
  const exited = new Promise(resolve => recovery.once("exit", resolve))
  process.kill(-recovery.pid, "SIGTERM")
  await Promise.race([exited, delay(2000)])
  if (recovery.exitCode === null && recovery.signalCode === null) {
    process.kill(-recovery.pid, "SIGKILL")
    await exited
  }
}

async function connected(page) {
  await page.waitForSelector("[data-phx-session].phx-connected")
}

try {
  const first = await browser.createBrowserContext()
  const startPage = await first.newPage()
  startPage.setDefaultTimeout(8_000)

  stage = "sign in and start"
  await startPage.evaluateOnNewDocument(() => {
    const property = Object.getOwnPropertyDescriptor(WebSocket.prototype, "onmessage")
    Object.defineProperty(WebSocket.prototype, "onmessage", {
      ...property,
      set(listener) {
        property.set.call(this, function(event) {
          if (window.__dropAssessmentReceipt && typeof event.data === "string" && event.data.includes("assessment-save-response")) {
            window.__dropAssessmentReceipt = false
            document.documentElement.dataset.assessmentReceiptDropped = "true"
            this.close(4000, "synthetic connection interruption")
            return
          }
          if (typeof listener === "function") return listener.call(this, event)
        })
      }
    })
  })

  await signIn(startPage, base)
  stage = "overdue Home settles before either mount offers Start"
  const response = await startPage.goto(home)
  assert.match(await response.text(), /id="assessment-start"/)
  await connected(startPage)
  await startPage.waitForSelector("#assessment-start")
  stage = "restriction after mount rejects Start without a save notice"
  await controlRight("restrict")
  await startPage.click("#assessment-start")
  await startPage.waitForFunction(text => document.querySelector("section[role=status] p")?.textContent.trim() === text,
    {}, locale === "af" ? "Ons kan nie nou hierdie assessering oopmaak nie. Gaan terug na Tuis." :
      "We can’t open this assessment right now. Go back to Home.")
  assert.equal(await startPage.$("#assessment-start, #assessment-question"), null)
  assert.ok(!(await startPage.evaluate(() => document.body.innerText)).includes(messages.saved))
  await controlRight("reopen")
  await startPage.goto(home)
  await connected(startPage)
  await Promise.all([startPage.waitForNavigation(), startPage.click("#assessment-start")])
  await connected(startPage)
  assert.equal(await startPage.$eval("html", html => html.lang), locale)
  const deadline = await visibleDeadline(startPage)

  stage = "empty mouse and keyboard submit focus the approved linked error"
  const validation = locale === "af" ? "Kies ’n antwoord voordat jy stoor." : "Choose an answer before saving."
  const submit = form + " button[type=submit]"
  for (const method of ["mouse", "keyboard"]) {
    if (method === "mouse") {
      await startPage.click(submit)
    } else {
      stage = "second empty submit on the same question refocuses the linked error"
      await startPage.focus(submit)
      assert.ok(await startPage.$eval(submit, button => button === document.activeElement))
      await startPage.keyboard.press("Enter")
    }
    await startPage.waitForFunction(expected => {
      const error = document.querySelector("#assessment-answer-error[role=alert]")
      return error && error === document.activeElement && error.textContent.trim() === expected &&
        document.querySelector("#assessment-question fieldset").getAttribute("aria-describedby") === error.id
    }, {timeout: 5000}, validation)
    await controlRight("unchanged")
  }

  stage = "keyboard Back/Next focus and localized announcement"
  await navigateWithKeyboard(startPage, "next", messages.q2)
  await navigateWithKeyboard(startPage, "back", messages.q1)

  stage = "native keyboard and reflow"
  await startPage.focus(radio)
  await startPage.keyboard.press("ArrowDown")
  await startPage.waitForFunction(sel =>
    [...document.querySelectorAll(sel)][1].checked, {}, radio)
  assert.ok(await startPage.evaluate(() =>
    document.activeElement.matches("input[type=radio]") && document.activeElement.matches(":focus-visible")
  ))
  await startPage.setViewport({width: 320, height: 800})
  await startPage.evaluate(() => { document.documentElement.style.fontSize = "200%" })
  assert.ok(await startPage.evaluate(() =>
    document.documentElement.scrollWidth <= innerWidth + 1
  ))
  await startPage.evaluate(() => { document.documentElement.style.removeProperty("font-size") })
  await startPage.keyboard.press("Tab")
  assert.ok(await startPage.evaluate(() => document.activeElement.matches("button[type=submit]")))

  stage = "owner rejection keeps the selected answer and offers a localized retry"
  await startPage.waitForSelector('[data-save-status="unsaved"]')
  await controlRight("reject")
  await startPage.keyboard.press("Enter")
  await startPage.waitForFunction(({failed, retry}) => {
    const status = document.querySelector("#assessment-save-status")
    const button = document.querySelector("#assessment-question button[type=submit]")
    return status.checkVisibility() && status.textContent.trim() === failed &&
      button.checkVisibility() && !button.disabled && button.textContent.trim() === retry
  }, {}, messages)
  assert.ok(await startPage.$$eval(radio, choices => choices[1].checked))
  await controlRight("unchanged")

  stage = "first save is visibly confirmed on retry without reselecting"
  await startPage.focus(submit)
  await startPage.keyboard.press("Enter")
  await startPage.waitForFunction(text => {
    const status = document.querySelector("#assessment-save-status")
    return status.checkVisibility() && status.textContent.trim() === text
  }, {}, messages.saved)

  const backHome = 'button[phx-click="home"]'
  const leaveTitle = locale === "af" ? "Wil jy weggaan sonder dat jou veranderinge as gestoor bevestig is?" :
    "Leave without a confirmed save?"
  stage = "a disconnected edit invalidates the old confirmation and permits a safe keyboard exit"
  await startPage.evaluate(() => window.liveSocket.disconnect())
  await startPage.waitForFunction(() => !window.liveSocket.socket.isConnected())
  await startPage.focus(radio)
  await startPage.keyboard.press("Space")
  await startPage.waitForFunction(() => !document.querySelector("#assessment-save-status").checkVisibility())
  await startPage.waitForSelector("#assessment-offline-edit", {visible:true})
  await startPage.click(submit)
  assert.equal(await startPage.$eval("#assessment-offline-edit", n => n.checkVisibility()), true)
  for (const keep of [true, false]) {
    await startPage.focus(backHome)
    await startPage.keyboard.press("Enter")
    await startPage.waitForFunction(text =>
      document.activeElement.textContent.trim() === text, {}, leaveTitle)
    if (keep) {
      await startPage.keyboard.press("Tab")
      await startPage.keyboard.press("Enter")
      assert.ok(await startPage.$eval(backHome, el => el === document.activeElement))
      assert.ok(await startPage.$eval(radio, el => el.checked))
    } else {
      await startPage.focus("#assessment-offline-leave a")
      await Promise.all([startPage.waitForNavigation(), startPage.keyboard.press("Enter")])
      assert.equal(startPage.url(), home)
    }
  }
  await connected(startPage)
  await Promise.all([startPage.waitForNavigation(), startPage.click("#assessment-continue")])
  await connected(startPage)
  await navigateWithKeyboard(startPage, "back", messages.q1)
  assert.ok(await startPage.$$eval(radio, choices => choices[1].checked))

  stage = "save reply loss after durable write"
  await startPage.evaluate(() => { window.__dropAssessmentReceipt = true })
  await startPage.click(submit)
  await startPage.waitForFunction(() => document.documentElement.dataset.assessmentReceiptDropped === "true")
  assert.ok(await startPage.$eval("#assessment-save-status", (n, saved) => !n.checkVisibility() || n.textContent.trim() !== saved, messages.saved))

  stage = "uncertainty message becomes visible"
  await startPage.waitForSelector("#assessment-connection-status", {visible:true})
  assert.equal(await startPage.$eval("#assessment-connection-status", n => n.textContent.trim()), messages.uncertain)
  const noticeKey = await startPage.$eval("#assessment-connection", n =>
    "newyou-assessment-notice:" + n.dataset.noticeScope
  )
  assert.equal(await startPage.evaluate(key => sessionStorage.getItem(key), noticeKey), "1")

  // Recover the same tab explicitly; this proves a real fresh connection
  // without relying on the browser's variable automatic backoff.
  stage = "same-tab reconnect keeps the pending marker and enables check"
  await startPage.reload({waitUntil:"domcontentloaded"})
  await connected(startPage)
  await startPage.waitForFunction(() => {
    const action = document.querySelector("#assessment-reconnected-check")
    return action && !action.hidden && !action.disabled
  })
  assert.equal(await startPage.$eval("#assessment-connection", n =>
    "newyou-assessment-notice:" + n.dataset.noticeScope
  ), noticeKey)
  assert.equal(await startPage.evaluate(key => sessionStorage.getItem(key), noticeKey), "1")

  stage = "empty submission on the next question preserves prior uncertainty"
  await startPage.waitForSelector("#assessment-question-heading")
  assert.equal(await startPage.$eval("#assessment-question-heading", n => n.textContent.trim()), messages.q2)
  await startPage.click(submit)
  await startPage.waitForSelector("#assessment-answer-error", {visible:true})
  assert.equal(await startPage.evaluate(key => sessionStorage.getItem(key), noticeKey), "1")
  await startPage.waitForSelector("#assessment-connection-status", {visible:true})

  stage = "same-tab Home warns about the unconfirmed save until the participant chooses to leave"
  for (const action of ["edit", "leave"]) {
    await startPage.focus(backHome)
    await startPage.keyboard.press("Enter")
    await startPage.waitForFunction(expected =>
      document.activeElement.id === "assessment-leave" && document.activeElement.textContent.trim() === expected,
      {}, leaveTitle)
    assert.equal(await startPage.evaluate(key => sessionStorage.getItem(key), noticeKey), "1")
    assert.notEqual(await startPage.$eval("#assessment-save-status", n => n.textContent.trim()), messages.saved)
    const choice = action === "edit" ? 'button[phx-click="edit"]' : "#assessment-leave-home"
    if (action === "edit") {
      await startPage.click(choice)
      await startPage.waitForSelector(backHome)
      await startPage.waitForSelector("#assessment-connection-status", {visible:true})
    } else {
      await Promise.all([startPage.waitForNavigation(), startPage.click(choice)])
      assert.equal(startPage.url(), home)
      await Promise.all([startPage.waitForNavigation(), startPage.click("#assessment-continue")])
      await connected(startPage)
      await startPage.waitForSelector("#assessment-connection-status", {visible:true})
    }
  }

  stage = "an unavailable recheck keeps the notice and exposes no prior screen"
  await controlRight("suspend")
  await startPage.click("#assessment-reconnected-check")
  await startPage.waitForSelector(form, {hidden:true})
  await startPage.waitForSelector("#assessment-connection-status", {visible:true})
  assert.equal(await startPage.evaluate(key => sessionStorage.getItem(key), noticeKey), "1")
  assert.notEqual(await startPage.$eval("#assessment-save-status", n => n.textContent.trim()), messages.saved)

  stage = "fallback Home also warns and Keep editing returns to recovery"
  await startPage.click(backHome)
  await startPage.waitForFunction(text => document.activeElement.id === "assessment-leave" &&
    document.activeElement.textContent.trim() === text, {}, leaveTitle)
  await startPage.click('button[phx-click="edit"]')
  await startPage.waitForSelector("#assessment-leave", {hidden:true})
  await startPage.waitForSelector("#assessment-reconnected-check", {visible:true})
  assert.equal(await startPage.evaluate(key => sessionStorage.getItem(key), noticeKey), "1")

  stage = "first owner read unavailable on same-tab hard reload"
  await startPage.setRequestInterception(true)
  let appRequest
  const holdApp = r => {
    if (new URL(r.url()).pathname === "/assets/js/app.js") appRequest = r
    else void r.continue()
  }
  startPage.on("request", holdApp)
  const oldOrigin = await startPage.evaluate(() => performance.timeOrigin)
  const firstHttp = startPage.waitForResponse(r =>
    r.request().isNavigationRequest() && r.url() === home + "/assessment")
  const reloading = startPage.reload({waitUntil:"domcontentloaded"})
  const rawHtml = await (await firstHttp).text()
  const unavailable = locale === "af" ? "Ons kan nie nou hierdie assessering oopmaak nie. Gaan terug na Tuis." :
    "We can’t open this assessment right now. Go back to Home."
  assert.ok(rawHtml.includes(unavailable))
  assert.ok(!rawHtml.includes('id="assessment-question"'))
  await startPage.waitForFunction(t => performance.timeOrigin !== t &&
    document.querySelector("a[data-assessment-home]"), {}, oldOrigin)
  assert.equal(await startPage.$("[data-phx-session].phx-connected"), null)
  assert.equal(await startPage.$(form), null)
  const nativeHome = "a[data-assessment-home]"
  await startPage.focus(nativeHome)
  await startPage.keyboard.press("Enter")
  await startPage.waitForFunction(text => document.activeElement.id === "assessment-local-leave" &&
    document.activeElement.textContent.trim() === text, {timeout:3500}, leaveTitle)
  await startPage.click("button[data-assessment-keep]")
  assert.equal(await startPage.$eval(nativeHome, n => n === document.activeElement), true)
  startPage.off("request", holdApp)
  await startPage.setRequestInterception(false)
  if (appRequest && !appRequest.isInterceptResolutionHandled()) await appRequest.continue()
  await reloading
  await connected(startPage)
  await startPage.waitForSelector("#assessment-connection-status", {visible:true, timeout:5000})
  assert.equal(await startPage.$eval("#assessment-connection-status", n => n.textContent.trim()), messages.uncertain)
  assert.equal(await startPage.evaluate(key => sessionStorage.getItem(key), noticeKey), "1")
  stage = "pending Home choices remain usable with the WebSocket disconnected"
  await startPage.evaluate(() => window.liveSocket.disconnect())
  await startPage.waitForFunction(() => !window.liveSocket.socket.isConnected())
  await startPage.focus(nativeHome)
  await startPage.keyboard.press("Enter")
  await startPage.waitForFunction(text => document.activeElement.id === "assessment-local-leave" &&
    document.activeElement.textContent.trim() === text, {}, leaveTitle)
  const goHome = "a[data-assessment-leave]"
  assert.equal(await startPage.$eval(goHome, n => n.href), home)
  await startPage.click("button[data-assessment-keep]")
  assert.equal(await startPage.$eval(nativeHome, n => n === document.activeElement), true)
  assert.equal(await startPage.$(form), null)
  assert.notEqual(await startPage.$eval("#assessment-save-status", n => n.textContent.trim()), messages.saved)
  // The unavailable owner cannot identify the attempt to the server. A new visit
  // to the same route has no entry-bound notice; do not imply it has a pending save.
  const cleanVisit = await first.newPage()
  observePage(cleanVisit)
  // Even when sessionStorage already contains this exact marker (e.g. copied
  // from an opener), a fresh history entry cannot use another entry's pointer.
  await cleanVisit.evaluateOnNewDocument(key => sessionStorage.setItem(key, "1"), noticeKey)
  await cleanVisit.goto(home + "/assessment")
  await connected(cleanVisit)
  assert.equal(await cleanVisit.$(form), null)
  assert.equal(await cleanVisit.$eval("#assessment-save-status", n => n.textContent.trim()), "")
  assert.equal(await cleanVisit.$$eval("#assessment-connection-status", ns => ns.some(n => n.checkVisibility())), false)
  await cleanVisit.focus(nativeHome)
  await Promise.all([cleanVisit.waitForNavigation(), cleanVisit.keyboard.press("Enter")])
  assert.equal(cleanVisit.url(), home)

  // With scripts off, no participant marker can be inspected; keep the generic
  // native Home action rather than trapping the participant or guessing a save.
  await cleanVisit.setJavaScriptEnabled(false)
  await cleanVisit.goto(home + "/assessment")
  assert.equal(await cleanVisit.$(form), null)
  await cleanVisit.focus(nativeHome)
  await Promise.all([cleanVisit.waitForNavigation(), cleanVisit.keyboard.press("Enter")])
  assert.equal(cleanVisit.url(), home)
  await cleanVisit.close()

  stage = "authorized recheck after restoration displays actual progress without claiming a save"
  // A retry is a real reload and keeps the pending warning if the owner is still unavailable.
  await Promise.all([startPage.waitForNavigation(), startPage.click("#assessment-reconnected-check")])
  await connected(startPage)
  await startPage.waitForSelector("#assessment-connection-status", {visible:true})
  await startPage.evaluate(() => window.liveSocket.disconnect())
  await startPage.waitForFunction(() => !window.liveSocket.socket.isConnected())
  await startPage.focus(nativeHome)
  await startPage.keyboard.press("Enter")
  await startPage.focus(goHome)
  await Promise.all([startPage.waitForNavigation(), startPage.keyboard.press("Enter")])
  assert.equal(startPage.url(), home)
  assert.equal(await startPage.evaluate(key => sessionStorage.getItem(key), noticeKey), "1")

  await controlRight("restore")
  await startPage.goto(home + "/assessment")
  await connected(startPage)
  await startPage.waitForSelector("#assessment-reconnected-check", {visible:true})
  assert.equal(await startPage.$eval("#assessment-connection", n => "newyou-assessment-notice:" + n.dataset.noticeScope), noticeKey)
  stage = "checking the earlier save preserves a new unsaved answer"
  await startPage.click(radio)
  await startPage.waitForSelector('[data-save-status="unsaved"]')
  await startPage.click("#assessment-reconnected-check")
  await startPage.waitForSelector("#assessment-connection-status", {hidden:true})
  assert.ok(await startPage.$eval(radio, el => el.checked))
  await startPage.waitForSelector('[data-save-status="unsaved"]', {visible:true})
  await startPage.reload()
  await connected(startPage)
  stage = "actual saved choice is present after the owner read"
  await startPage.waitForSelector("#assessment-question-heading")
  const currentQuestion = await startPage.$eval("#assessment-question-heading", n => n.textContent.trim())
  if (currentQuestion === messages.q2) await navigateWithKeyboard(startPage, "back", messages.q1)
  else assert.equal(currentQuestion, messages.q1)
  await startPage.waitForFunction(sel => [...document.querySelectorAll(sel)][1]?.checked, {}, radio)
  assert.equal(await startPage.evaluate(key => sessionStorage.getItem(key), noticeKey), null)
  assert.notEqual(await startPage.$eval("#assessment-save-status", n => n.textContent.trim()), messages.saved)
  stage = "Home returns directly after the owner check clears uncertainty"
  await Promise.all([startPage.waitForNavigation(), startPage.click(backHome)])
  assert.equal(startPage.url(), home)
  await first.close()

  stage = "fresh BEAM startup"
  await bootRecovery()

  stage = "fresh signed-in browser resumes on the fresh BEAM"
  const second = await browser.createBrowserContext()
  const returnPage = await second.newPage()
  await signIn(returnPage, recoveryBase)
  await returnPage.goto(`${recoveryBase}/participant/${locale}`)
  await connected(returnPage)
  await returnPage.waitForSelector("#assessment-continue")
  assert.equal(await returnPage.$(form), null)
  await Promise.all([returnPage.waitForNavigation(), returnPage.click("#assessment-continue")])
  await connected(returnPage)
  assert.equal((await returnPage.$eval("#assessment-question-heading", n => n.textContent)).trim(), messages.q2)
  assert.equal(await visibleDeadline(returnPage), deadline)
  await returnPage.click('button[phx-click="back"]')
  await returnPage.waitForFunction(sel => [...document.querySelectorAll(sel)][1].checked, {}, radio)
  await second.close()
  stage = "recovery BEAM diagnostic checks"
  const verified = once(recovery, "exit", {signal: AbortSignal.timeout(10_000)})
  recovery.stdin.end("verify\n")
  assert.deepEqual(await verified, [0, null])
  assert.deepEqual(errors, [])

  console.log(`PASS ${locale}: sign-in, overdue Home settlement, denied Start recovery, repeated empty saves refocus the linked error, owner rejection and retry, both BEAM diagnostics, browser signals, native keyboard, 320px reflow at 200% text, offline edit and keyboard exit, draft retained on recheck, lost confirmation and reload, Home warning with both choices, first unavailable hard reload warns before LiveView and after socket loss, fresh entry never borrows its pending marker, authoritative recovery clears it and permits direct Home, fresh browser and BEAM durable resume`)
} catch (error) {
  console.error(`FAIL ${locale} at ${stage}: ${error.constructor.name}, client errors=${errors.length}`)
  process.exitCode = 1
} finally {
  control.close()
  await browser.close()
  await stopRecovery()
}
