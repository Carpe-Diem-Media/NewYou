// Run against a loopback TEST preview using external browser tooling.
import assert from "node:assert/strict"
import {createRequire} from "node:module"
import {resolve} from "node:path"

const require = createRequire(resolve(process.env.BROWSER_TOOLS_ROOT || ".", "package.json"))
const puppeteer = require("puppeteer-core")
const base = process.env.DESIGN_SYSTEM_URL || "http://localhost:4827"
assert.ok(["localhost", "127.0.0.1"].includes(new URL(base).hostname))
const browser = await puppeteer.launch({
  executablePath: process.env.CHROME_PATH || "/usr/bin/google-chrome",
  headless: true,
})

try {
  const page = await browser.newPage()
  const errors = []
  page.on("pageerror", error => errors.push(error.message))
  page.setDefaultTimeout(8000)
  await page.setViewport({width: 1440, height: 1050})
  const wait = selector => page.waitForSelector(selector, {visible: true})
  const click = async selector => {
    await wait(selector)
    await page.click(selector)
  }
  const go = name => click(`nav [phx-value-screen="${name}"]`)
  // Fill a genuine multi-field lesson while a previous form change is in flight.
  // Each new change must survive older replies, including after losing focus.
  const block = (type, options = []) => ({
    id: type, type, title: type, body: "Sample activity", options, answer: 0, url: "", feedback: "",
  })
  const topic = {id: "topic", title: "Practice", blocks: [
    block("action"), block("form", ["First", "Second", "Third"]),
  ]}
  const lesson = {id: "lesson", title: "Quick answers", layout: "exercise", day: 1, topics: [topic]}
  const draft = {
    id: "course", title: "Form practice", summary: "", cover: "/images/guide/hills.jpg",
    mode: "free", duration: 0, certificate: true, modules: [{id: "module", title: "Start", lessons: [lesson]}],
  }
  await page.goto(`${base}/dev/learn`)
  await page.waitForSelector(".phx-connected")
  await go("studio")
  await click("details summary")
  await page.$eval("textarea[name=json]", (el, json) => { el.value = json }, JSON.stringify(draft))
  await click("form[phx-submit=import] button")
  await click("[phx-click=publish]")
  await click("form[phx-submit=manage-create] button.learn-btn")
  await wait(".learn-notice")
  await go("home")
  await click("#learn-resume")
  const fields = "form[phx-submit=complete] input[type=text]"
  const answers = ["Red", "Blue", "Green"]
  await wait(fields)
  await page.$$eval(fields, (inputs, values) => {
    inputs[0].form.querySelector("input[type=checkbox]").click()
    inputs.forEach((input, i) => {
      input.focus()
      input.value = values[i]
      input.dispatchEvent(new Event("input", {bubbles: true}))
    })
  }, answers)
  await page.waitForFunction(() => !document.querySelector(".phx-change-loading"))
  const values = () => page.$$eval(fields, els => els.map(el => el.value))
  assert.deepEqual(await values(), answers, "Autosave must not erase later fields")
  await page.keyboard.press("Tab")
  await page.waitForFunction(() => !document.querySelector(".phx-change-loading"))
  await page.reload()
  await page.waitForSelector(".phx-connected")
  await click("#learn-resume")
  await wait(fields)
  assert.deepEqual(await values(), answers, "All fields should survive reload")
  await click(".learn-player-actions button")
  await wait("#learn-print")
  await go("library")
  await click(".learn-grid article:first-child [phx-click=start]")
  const reviewed = '.learn-block[data-type="form"] input[type=text]:disabled'
  await wait(reviewed)
  assert.deepEqual(await page.$$eval(reviewed, els => els.map(el => el.value)), answers)
  assert.deepEqual(errors, [])
  console.log("Rapid multi-field answers survived autosave, reload and completion.")
} finally {
  await browser.close()
}
