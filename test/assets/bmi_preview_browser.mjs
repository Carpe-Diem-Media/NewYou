// Run against a local preview with the external browser tools in design_system.md.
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
  for (const path of ["/dev/frames/preview#frame-progress", "/dev/operations/health"]) {
    const page = await browser.newPage()
    const traffic = []
    const network = await page.createCDPSession()
    await network.send("Network.enable")
    network.on("Network.webSocketFrameSent", event => traffic.push(event.response.payloadData))
    network.on("Network.requestWillBeSent", event => traffic.push(event.request.url, event.request.postData || ""))
    await page.setViewport({width: 320, height: 800})
    await page.emulateMediaFeatures([{name: "prefers-reduced-motion", value: "reduce"}])
    const response = await page.goto(base + path)
    assert.equal(response.status(), 200)
    const root = "#bmi-preview"
    const form = root + " form:not([hidden])"
    const height = form + " input[name=height]"
    const weight = form + " input[name=weight]"
    const result = () => page.$eval(form + " output", el => el.value)
    await page.waitForSelector(root + " fieldset:enabled", {visible: true})
    await page.focus(height)
    await page.keyboard.press("Enter")
    assert.equal(await page.$eval(height, el => el.matches(":focus[aria-invalid=true]")), true)
    await page.keyboard.type("0")
    await page.keyboard.press("Enter")
    assert.equal(await result(), "")
    assert.equal(await page.$eval(height, el => el.getAttribute("aria-invalid")), "true")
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
    await page.click(form + " button[type=reset]")
    assert.equal(await result(), "")
    assert.equal(await page.$eval(height, el => el.value), "")
    await page.setViewport({width: 1280, height: 900})
    await page.select(root + " select", "af")
    await page.type(height, "170,5")
    await page.type(weight, "70,12345")
    await page.click(form + " button[type=submit]")
    assert.equal(await result(), "24,1 kg/m²")
    assert.equal(page.url(), base + path)
    const sample = /70(?:[.,]|%2C)12345/i
    assert.ok(traffic.every(value => !sample.test(value)), "sample leaked into traffic")
    assert.ok(await page.evaluate(() => [localStorage, sessionStorage].every(store =>
      !/70[.,]12345/.test(JSON.stringify(store)))))
    await page.reload()
    await page.waitForSelector(root + " fieldset:enabled", {visible: true})
    assert.ok(await page.$$eval(root + " input", fields => fields.every(field => field.value === "")))
    await page.close()
    console.log(path, "PASS")
  }
} finally {
  await browser.close()
}
