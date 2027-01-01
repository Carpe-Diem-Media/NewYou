// Run against a local preview with the external browser tools in design_system.md.
import assert from "node:assert/strict"
import {createRequire} from "node:module"
import {resolve} from "node:path"
import {contrastRatio} from "../../assets/js/design_system.js"

const require = createRequire(resolve(process.env.BROWSER_TOOLS_ROOT || ".", "package.json"))
const puppeteer = require("puppeteer-core")
const base = process.env.DESIGN_SYSTEM_URL || "http://127.0.0.1:4237"
const root = "#bmi-preview"
const form = root + " form:not([hidden])"
const height = form + " input[name=height]"
const weight = form + " input[name=weight]"
const language = root + " select"
const markers = /(?:170(?:[.,]|%2C|%2E)51234|70(?:[.,]|%2C|%2E)12345)/i

// An offset outline sits on the surrounding surface, not the control's fill.
async function focusRing(control) {
  await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)))
  const ctx = document.createElement("canvas").getContext("2d", {willReadFrequently: true})
  function rgba(color) {
    ctx.clearRect(0, 0, 1, 1)
    ctx.fillStyle = color
    ctx.fillRect(0, 0, 1, 1)
    return [...ctx.getImageData(0, 0, 1, 1).data]
  }
  const style = getComputedStyle(control)
  const outline = rgba(style.outlineColor)
  for (let parent = control.parentElement; parent; parent = parent.parentElement) {
    const surface = getComputedStyle(parent)
    const ground = rgba(surface.backgroundColor)
    if (surface.backgroundImage !== "none") return null
    if (!ground[3]) continue
    if (ground[3] !== 255 || outline[3] !== 255) return null
    return {
      visible: control.matches(":focus-visible") && control.checkVisibility() &&
        style.outlineStyle === "solid" && parseFloat(style.outlineWidth) >= 2 &&
        parseFloat(style.outlineOffset) >= 2,
      outline: outline.slice(0, 3), ground: ground.slice(0, 3),
    }
  }
  return null
}

async function checkFocus(page, path, theme) {
  await page.evaluate(value => { document.documentElement.dataset.theme = value }, theme)
  await page.focus(height)
  await page.keyboard.down("Shift")
  await page.keyboard.press("Tab")
  await page.keyboard.up("Shift")
  for (const selector of [language, height, weight, form + " button[type=submit]", form + " button[type=reset]"]) {
    if (selector !== language) await page.keyboard.press("Tab")
    const ring = await page.$eval(selector, focusRing)
    assert.ok(ring?.visible, theme + " visible keyboard focus on " + selector)
    const ratio = contrastRatio(ring.outline, ring.ground)
    console.log(path, theme, selector, ring.outline, ring.ground, ratio?.toFixed(2))
    assert.ok(ratio >= 3, theme + " focus contrast on " + selector + ": " + ratio)
  }
}

// Never persist exception messages, full URLs, call arguments or stack traces.
function localSource(details, path) {
  for (const frame of [...(details.stackTrace?.callFrames || []), details]) {
    if (!URL.canParse(frame.url)) continue
    const url = new URL(frame.url)
    if (url.origin !== new URL(base).origin) continue
    if (!["/assets/js/app.js", path.split("#")[0]].includes(url.pathname)) continue
    return url.pathname + ":" + (frame.lineNumber + 1) + ":" + (frame.columnNumber + 1)
  }
  return "unknown"
}

const browser = await puppeteer.launch({
  executablePath: process.env.CHROME_PATH || "/usr/bin/google-chrome",
  headless: true,
})

try {
  for (const path of ["/dev/frames/preview#frame-progress", "/dev/operations/health"]) {
    const page = await browser.newPage()
    let leaked = false
    let errors = 0
    let stage = "startup"
    let action = "no-script load"
    const network = await page.createCDPSession()
    network.on("Runtime.exceptionThrown", ({exceptionDetails: details}) => {
      if (++errors > 8) return
      const name = details.exception?.className
      const kind = ["Error", "TypeError", "SyntaxError", "ReferenceError", "RangeError", "DOMException"].includes(name)
        ? name : "unknown"
      console.error({path, stage, action, kind, source: localSource(details, path)})
    })
    await network.send("Runtime.enable")
    await network.send("Network.enable")
    network.on("Network.webSocketFrameSent", event => { leaked ||= markers.test(event.response.payloadData) })
    network.on("Network.requestWillBeSent", ({request}) => {
      leaked ||= markers.test(request.url) || markers.test(request.postData || "")
    })
    await page.setViewport({width: 320, height: 800})
    await page.emulateMediaFeatures([{name: "prefers-reduced-motion", value: "reduce"}])
    await page.setJavaScriptEnabled(false)
    const response = await page.goto(base + path)
    assert.equal(response.status(), 200)
    assert.ok(await page.$eval(root + " fieldset", el => el.disabled))
    action = "mount"
    await page.setJavaScriptEnabled(true)
    await page.reload()
    const result = () => page.$eval(form + " output", el => el.value)
    await page.waitForSelector(root + " fieldset:enabled", {visible: true})
    await page.evaluate(() => document.fonts.ready)
    stage = "interaction"
    action = "English validation"
    await page.focus(height)
    await page.keyboard.press("Enter")
    assert.equal(await page.$eval(height, el => el.matches(":focus[aria-invalid=true]")), true)
    await page.keyboard.type("0")
    await page.keyboard.press("Enter")
    assert.equal(await result(), "")
    assert.equal(await page.$eval(height, el => el.getAttribute("aria-invalid")), "true")
    action = "calculate and edit"
    await page.keyboard.press("Backspace")
    await page.keyboard.type("170")
    await page.keyboard.press("Tab")
    await page.keyboard.type("70")
    await page.keyboard.press("Enter")
    assert.equal(await result(), "24.2 kg/m²")
    await page.keyboard.type(".12345")
    assert.equal(await result(), "")
    await page.keyboard.press("Enter")
    assert.equal(await result(), "24.3 kg/m²")
    assert.ok(await page.$eval(root, el => el.scrollWidth <= el.clientWidth && el.getBoundingClientRect().right <= innerWidth))
    action = "reset"
    await page.click(form + " button[type=reset]")
    assert.equal(await result(), "")
    assert.ok(await page.$eval(height, el => el.value === ""))
    action = "Afrikaans validation"
    await page.select(language, "af")
    await page.type(height, "175cm")
    await page.keyboard.press("Enter")
    assert.equal(await result(), "")
    assert.ok(await page.$eval(height, field => {
      const error = document.getElementById(field.getAttribute("aria-describedby"))
      return field.matches(":focus[aria-invalid=true]") && error?.id === field.id + "-error" &&
        error.checkVisibility() && error.textContent.trim().length > 0
    }))
    assert.ok(await page.$eval(root, el => el.scrollWidth <= el.clientWidth && el.getBoundingClientRect().right <= innerWidth))
    for (const theme of ["light", "dark"]) {
      action = theme + " keyboard focus"
      await checkFocus(page, path, theme)
    }
    action = "forced colors"
    await network.send("Emulation.setEmulatedMedia", {features: [{name: "forced-colors", value: "active"}]})
    assert.ok(await page.evaluate(() => matchMedia("(forced-colors: active)").matches))
    const forced = await page.$eval(form + " button[type=reset]", focusRing)
    assert.ok(forced?.visible && contrastRatio(forced.outline, forced.ground) >= 3)
    await network.send("Emulation.setEmulatedMedia", {features: []})
    action = "Afrikaans calculation"
    await page.keyboard.press("Enter")
    assert.ok(await page.$eval(height, el => el.value === ""))
    await page.setViewport({width: 1280, height: 900})
    await page.type(height, "170,51234")
    await page.type(weight, "70,12345")
    await page.click(form + " button[type=submit]")
    assert.equal(await result(), "24,1 kg/m²")
    assert.ok(page.url() === base + path, "URL changed")
    assert.ok(await page.evaluate(pattern => {
      const sample = new RegExp(pattern, "i")
      return [localStorage, sessionStorage].every(store => !sample.test(JSON.stringify(store)))
    }, markers.source), "sample leaked into storage")
    stage = "teardown"
    if (path === "/dev/operations/health") {
      stage = "interaction"
      action = "same-mounted team navigation"
      await page.waitForFunction(() => window.liveSocket?.isConnected())
      // A token on the existing document proves each transition is a LiveView patch, not a reload.
      await page.evaluate(() => { window.__bmiTeamView = true })
      const team = name => page.click(`button[phx-value-team="${name}"]`)
      const waitCentre = name => page.waitForFunction(value =>
        location.pathname === "/dev/operations" &&
        document.querySelector(`#operations-results-centre-${value}`), {}, name)
      const queue = () => page.$$eval("#workspace section tbody button[phx-value-id]", rows =>
        rows.map(row => row.getAttribute("phx-value-id")))
      const overview = () => page.$("#workspace > .desk__split .desk__grid, #workspace > .desk__split figure")
      await team("Care team")
      await waitCentre("Care-team")
      assert.deepEqual(await queue(), ["intake", "care"])
      assert.equal(await overview(), null)
      assert.equal(await page.$(root), null)
      await page.click('nav a[href="/dev/operations/health"]')
      await page.waitForSelector(root + " fieldset:enabled", {visible: true})
      assert.ok(await page.evaluate(() => window.__bmiTeamView))
      assert.equal(await page.$eval(height, el => el.value), "")
      await page.type(height, "170.51234")
      await page.type(weight, "70.12345")
      await page.click(form + " button[type=submit]")
      assert.equal(await result(), "24.1 kg/m²")
      await team("Nutrition team")
      await waitCentre("Nutrition-team")
      assert.deepEqual(await queue(), ["plans"])
      assert.equal(await page.$(root), null)
      assert.equal(await overview(), null)
      assert.equal(await page.$('nav a[href="/dev/operations/health"]'), null)
      assert.ok(await page.evaluate(() => window.__bmiTeamView))
      await team("All teams")
      await waitCentre("All-teams")
      assert.deepEqual(await queue(), ["intake", "plans", "care"])
      assert.ok(await overview())
      assert.equal(await page.$(root), null)
      await page.click('nav a[href="/dev/operations/health"]')
      await page.waitForSelector(root + " fieldset:enabled", {visible: true})
      assert.ok(await page.evaluate(() => window.__bmiTeamView))
      assert.ok(await page.$$eval(root + " input", fields => fields.every(field => field.value === "")))
      assert.equal(await overview(), null)
      stage = "teardown"
    }
    action = "reload"
    await page.reload()
    await page.waitForSelector(root + " fieldset:enabled", {visible: true})
    assert.ok(await page.$$eval(root + " input", fields => fields.every(field => field.value === "")))
    action = "close"
    await page.close()
    assert.ok(!leaked, "sample leaked into traffic")
    if (errors) {
      console.error(path, "uncaught page exceptions", errors)
      process.exitCode = 1
    } else {
      console.log(path, "PASS")
    }
  }
} finally {
  await browser.close()
}
