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
  const publish = "#learn-editor button[type=submit][name=intent][value=publish]"
  await wait(publish)
  assert.ok(await page.$eval(publish, button => button.form?.matches("#learn-editor form[phx-submit=editor-save]") && button.form.elements.namedItem("item_id")?.value && button.form.elements.namedItem("editor_generation") && button.formNoValidate))
  await click(publish)
  await wait("form[phx-submit=manage-create]")
  await click("form[phx-submit=manage-create] button.learn-btn")
  await wait(".learn-notice")
  await go("home")
  await click("#learn-resume")
  const fields = "form[phx-submit=complete] input[type=text]"
  const answers = ["Red", "Blue", "Green"]
  await wait(fields)
  const complete = '.learn-player-actions button[type=submit]'
  assert.ok(await page.$$eval(fields, inputs => inputs.length === 3 && inputs.every(input => input.value === "")))
  // Whitespace satisfies native required but remains semantically empty on server validation.
  assert.ok(await page.$$eval(fields, inputs => {
    inputs.forEach(input => { input.value = " " })
    return inputs.every(input => input.validity.valid && input.value.trim() === "")
  }))
  await click(complete)
  await page.waitForSelector('#learning-error[role=alert]', {visible: true})
  await page.waitForFunction(selector => {
    const inputs = [...document.querySelectorAll(selector)]
    const error = document.getElementById('learning-error')
    return inputs.length === 3 && error?.getAttribute('role') === 'alert' &&
      document.querySelectorAll('#learning-error').length === 1 &&
      inputs.every(input => input.getAttribute('aria-describedby') === error.id && input.getAttribute('aria-invalid') === 'true')
  }, {}, fields)
  assert.equal(await page.$('#learn-print'), null)
  assert.ok(await page.$(complete))
  const fieldNames = await page.$$eval(fields, inputs => inputs.map(input => input.name))
  assert.equal(fieldNames.length, answers.length)
  const actionName = await page.$eval(fields, input => input.form.querySelector("input[type=checkbox]").name)
  const network = await page.createCDPSession()
  await network.send("Network.enable")
  const pendingReplies = new Set()
  let confirmSaved
  const confirmedSaved = new Promise(resolve => { confirmSaved = resolve })
  const decode = ({response}) => {
    try { return JSON.parse(response.payloadData) } catch { return null }
  }
  network.on("Network.webSocketFrameSent", event => {
    const message = decode(event)
    if (!Array.isArray(message) || message[3] !== "event" || message[4]?.event !== "respond" || typeof message[4].value !== "string") return
    const values = new URLSearchParams(message[4].value)
    if (fieldNames.every((name, i) => values.get(name) === answers[i]) && values.getAll(actionName).includes("yes")) pendingReplies.add(`${event.requestId}:${message[1]}`)
  })
  network.on("Network.webSocketFrameReceived", event => {
    const message = decode(event)
    if (Array.isArray(message) && message[3] === "phx_reply" && message[4]?.status === "ok" && pendingReplies.has(`${event.requestId}:${message[1]}`)) confirmSaved()
  })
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
  let timeout
  try {
    await Promise.race([confirmedSaved, new Promise((_, reject) => {
      timeout = setTimeout(() => reject(new Error("The complete rapid autosave was not acknowledged")), 8000)
    })])
  } finally {
    clearTimeout(timeout)
    await network.detach()
  }
  await page.waitForFunction(() => !document.querySelector(".phx-change-loading"))
  await page.waitForFunction(selector => {
    const inputs = [...document.querySelectorAll(selector)]
    return inputs.length === 3 && !document.getElementById('learning-error') &&
      inputs.every(input => !input.hasAttribute('aria-describedby') && !input.hasAttribute('aria-invalid')) &&
      !inputs[0].closest('fieldset')?.hasAttribute('aria-describedby') &&
      !inputs[0].closest('fieldset')?.hasAttribute('aria-invalid')
  }, {}, fields)
  assert.deepEqual(await values(), answers, 'Corrected rapid answers survive server acknowledgement')
  await page.reload()
  await page.waitForSelector(".phx-connected")
  await click("#learn-resume")
  await wait(fields)
  assert.deepEqual(await values(), answers, "All fields should survive reload")
  await click(".learn-player-actions button")
  await wait("#learn-print")
  await go("library")
  await click(".learn-grid article:first-child [phx-click=start]")
  const reviewed = '.learn-block[data-type="form"] input[type=text]'
  await wait(reviewed)
  assert.deepEqual(await page.$$eval(reviewed, els => els.map(el => [el.value, el.matches(':disabled')])), answers.map(value => [value, true]))
  assert.equal(await page.$('.learn-player-actions button'), null)
  assert.deepEqual(errors, [])
  console.log("Rapid multi-field answers survived autosave, reload and completion.")
} finally {
  await browser.close()
}
